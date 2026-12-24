import argparse
import hashlib
import json
import os
import shutil
import sqlite3
import subprocess
import sys
import time
from datetime import datetime, timezone


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def run_sqlite_backup_and_restore_drill(source_db_path: str, backup_dir: str) -> dict:
    """
    F-13 Automated Backup & Timed Restore Drill for SQLite verification target.
    """
    started = time.perf_counter()
    os.makedirs(backup_dir, exist_ok=True)
    ts = datetime.now(timezone.utc).strftime("%Y%m%d_%H%M%S")
    backup_path = os.path.join(backup_dir, f"safesignal_backup_{ts}.db")
    restored_path = os.path.join(backup_dir, f"safesignal_restored_verify_{ts}.db")

    src_conn = sqlite3.connect(source_db_path)
    bak_conn = sqlite3.connect(backup_path)
    with bak_conn:
        src_conn.backup(bak_conn)
    bak_conn.close()
    src_counts = {
        "users": src_conn.execute("SELECT COUNT(*) FROM users").fetchone()[0],
        "incidents": src_conn.execute("SELECT COUNT(*) FROM incidents").fetchone()[0],
        "audit_log": src_conn.execute("SELECT COUNT(*) FROM audit_log").fetchone()[0],
    }
    src_conn.close()

    digest = sha256_file(backup_path)

    # Restore backup to isolated target & verify integrity
    shutil.copy2(backup_path, restored_path)
    rst_conn = sqlite3.connect(restored_path)
    integrity = rst_conn.execute("PRAGMA integrity_check").fetchone()[0]
    rst_counts = {
        "users": rst_conn.execute("SELECT COUNT(*) FROM users").fetchone()[0],
        "incidents": rst_conn.execute("SELECT COUNT(*) FROM incidents").fetchone()[0],
        "audit_log": rst_conn.execute("SELECT COUNT(*) FROM audit_log").fetchone()[0],
    }
    rst_conn.close()

    elapsed_ms = round((time.perf_counter() - started) * 1000.0, 2)
    matched = (integrity == "ok") and (src_counts == rst_counts)
    return {
        "status": "PASSED" if matched else "FAILED",
        "backend": "sqlite",
        "backup_path": os.path.abspath(backup_path),
        "restored_verify_path": os.path.abspath(restored_path),
        "sha256": digest,
        "integrity_check": integrity,
        "source_counts": src_counts,
        "restored_counts": rst_counts,
        "elapsed_ms": elapsed_ms,
    }


def run_postgres_backup_and_restore_drill(pg_url: str, backup_dir: str, restore_test_url: str) -> dict:
    """F-13 Automated pg_dump + pg_restore timed drill for PostgreSQL 16 + PostGIS."""
    started = time.perf_counter()
    os.makedirs(backup_dir, exist_ok=True)
    ts = datetime.now(timezone.utc).strftime("%Y%m%d_%H%M%S")
    dump_path = os.path.join(backup_dir, f"safesignal_pg_{ts}.dump")

    subprocess.run(["pg_dump", "-Fc", "-f", dump_path, pg_url], check=True)
    subprocess.run(["pg_restore", "--clean", "--if-exists", "-d", restore_test_url, dump_path], check=True)
    elapsed_ms = round((time.perf_counter() - started) * 1000.0, 2)
    return {
        "status": "PASSED",
        "backend": "postgresql",
        "backup_path": os.path.abspath(dump_path),
        "sha256": sha256_file(dump_path),
        "elapsed_ms": elapsed_ms,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="SafeSignal automated DB backup and restore drill (F-13)")
    parser.add_argument("--sqlite-db", default="safesignal_gateway.db")
    parser.add_argument("--pg-url", default="")
    parser.add_argument("--pg-restore-url", default="")
    parser.add_argument("--backup-dir", default="backups")
    args = parser.parse_args()

    if args.pg_url:
        report = run_postgres_backup_and_restore_drill(args.pg_url, args.backup_dir, args.pg_restore_url or args.pg_url)
    else:
        report = run_sqlite_backup_and_restore_drill(args.sqlite_db, args.backup_dir)

    print(json.dumps(report, indent=2))
    return 0 if report["status"] == "PASSED" else 1


if __name__ == "__main__":
    sys.exit(main())
