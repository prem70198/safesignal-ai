import copy
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from verify_tflite_mobile import validate_manifest_dict, verify_model_against_manifest


ROOT_ML = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CANONICAL_MANIFEST = os.path.join(ROOT_ML, "model_manifest.json")
SMOKE_MODEL = os.path.join(ROOT_ML, "artifacts", "safesignal_acoustic_smoketest.tflite")
SMOKE_MANIFEST = os.path.join(ROOT_ML, "artifacts", "model_manifest.smoketest.json")
KWS_MODEL = os.path.join(ROOT_ML, "artifacts", "safesignal_kws_v1.tflite")
KWS_MANIFEST = os.path.join(ROOT_ML, "artifacts", "model_manifest.kws_v1.json")


class TestVerifyTfliteMobile(unittest.TestCase):
    def test_canonical_manifest_keeps_tbd_in_dev_but_fails_strict(self):
        with open(CANONICAL_MANIFEST, "r", encoding="utf-8") as f:
            manifest = json.load(f)

        # Structural dev check passes
        self.assertEqual(validate_manifest_dict(manifest, strict=False), [])

        # Strict release check rejects unresolved TBD fields
        strict_errs = validate_manifest_dict(manifest, strict=True)
        self.assertTrue(any("TBD" in e for e in strict_errs))

    def test_rejects_d03_non_inside_model_preprocessing(self):
        with open(CANONICAL_MANIFEST, "r", encoding="utf-8") as f:
            bad = json.load(f)
        bad["input"]["preprocessing"] = "dart_mfcc"
        errs = validate_manifest_dict(bad, strict=False)
        self.assertTrue(any("D-03" in e for e in errs))

    def test_smoke_model_passes_contract_and_builtin_ops(self):
        ok, report = verify_model_against_manifest(SMOKE_MODEL, SMOKE_MANIFEST, strict=False)
        self.assertTrue(ok, msg=f"Verification failed: {report}")
        self.assertEqual(report["errors"], [])
        self.assertNotIn("CUSTOM", report["operators"])
        self.assertFalse(any(op.startswith("Flex") for op in report["operators"]))

    def test_tampered_sha256_is_rejected(self):
        with open(SMOKE_MANIFEST, "r", encoding="utf-8") as f:
            bad = json.load(f)
        bad["sha256"] = "0" * 64
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as tf:
            json.dump(bad, tf)
            tmp_path = tf.name
        try:
            ok, report = verify_model_against_manifest(SMOKE_MODEL, tmp_path, strict=False)
            self.assertFalse(ok)
            self.assertTrue(any("SHA-256 mismatch" in e for e in report["errors"]))
        finally:
            os.remove(tmp_path)

    def test_strict_rejects_smoketest_model(self):
        ok, report = verify_model_against_manifest(SMOKE_MODEL, SMOKE_MANIFEST, strict=True)
        self.assertFalse(ok)
        self.assertTrue(any("smoketest" in e for e in report["errors"]))

    def test_release_kws_v1_passes_strict_contract(self):
        ok, report = verify_model_against_manifest(KWS_MODEL, KWS_MANIFEST, strict=True)
        self.assertTrue(ok, msg=f"Strict verification failed: {report}")
        self.assertEqual(report["errors"], [])
        self.assertNotIn("CUSTOM", report["operators"])
        self.assertFalse(any(op.startswith("Flex") for op in report["operators"]))


if __name__ == "__main__":
    unittest.main()
