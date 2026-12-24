import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from evaluate_model import (
    _run_self_test_fixtures,
    format_markdown_table,
    generate_model_card_markdown,
)
from retrain_from_feedback import (
    build_v2_keyword_scaffold,
    extract_consented_feedback_dataset,
)
from verify_tflite_mobile import (
    validate_manifest_dict,
    verify_model_against_manifest,
)


ROOT_ML = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SMOKE_MODEL = os.path.join(ROOT_ML, "artifacts", "safesignal_acoustic_smoketest.tflite")
SMOKE_MANIFEST = os.path.join(ROOT_ML, "artifacts", "model_manifest.smoketest.json")


class TestPhase4EvalAndRetrain(unittest.TestCase):
    def test_campus_noise_language_and_placement_stratification(self):
        res = _run_self_test_fixtures(SMOKE_MODEL, SMOKE_MANIFEST, threshold=0.30)
        for cond in ("open_air", "pocket", "bag", "badge_mic"):
            self.assertIn(cond, res["by_condition"])

        for noise in ("indian_horn", "hostel_laughter", "cloth_rubbing", "ceiling_fan", "film_audio"):
            self.assertIn(noise, res["by_noise_type"])

        for lang in ("nonverbal", "hi", "en", "hinglish", "ambient"):
            self.assertIn(lang, res["by_language"])

        self.assertTrue(len(res["known_weak_spots"]) >= 1)
        md = format_markdown_table(res)
        self.assertIn("| Noise Type | indian_horn |", md)
        self.assertIn("| Language | hinglish |", md)
        self.assertIn("| Condition | badge_mic |", md)

        import json
        with open(SMOKE_MANIFEST, "r", encoding="utf-8") as f:
            manifest = json.load(f)
        card = generate_model_card_markdown(res, manifest)
        self.assertIn("## Known Weak Spots (`F-18`)", card)
        self.assertIn("D-06 v1 scope", card)

    def test_strict_verifier_requires_non_empty_known_weak_spots(self):
        import json
        with open(SMOKE_MANIFEST, "r", encoding="utf-8") as f:
            manifest = json.load(f)

        # Convert to synthetic release candidate to isolate strict weak_spots check
        manifest["model_id"] = "safesignal_distress_v1"
        manifest["model_version"] = "1.0.0"
        manifest["min_app_version"] = "1.0.0"
        manifest["thresholds"] = {"distress": 0.72, "gate_rms_db": -36.0}
        manifest["cooldown_seconds"] = 15
        manifest["eval_report"] = "ml/MODEL_CARD.md"
        manifest["known_weak_spots"] = []

        errs = validate_manifest_dict(manifest, strict=True)
        self.assertTrue(any("known_weak_spots" in e for e in errs))

        manifest["known_weak_spots"] = ["Pocket attenuation requires badge_mic fallback."]
        errs_ok = validate_manifest_dict(manifest, strict=True)
        self.assertEqual(errs_ok, [])

    def test_consent_gated_feedback_extraction_excludes_revoked_users(self):
        consents = [
            {"user_id": "u_allow", "type": "ai_feedback_clip_share", "granted": True},
            {"user_id": "u_revoked", "type": "ai_feedback_clip_share", "granted": True},
            {"user_id": "u_revoked", "type": "ai_feedback_clip_share", "granted": False},
        ]
        feedback_entries = [
            {"id": "fb_1", "prompt_event_id": "pe_1", "user_id": "u_allow", "false_alarm": True},
            {"id": "fb_2", "prompt_event_id": "pe_2", "user_id": "u_revoked", "false_alarm": False},
            {"id": "fb_3", "prompt_event_id": "pe_3", "user_id": "u_missing", "false_alarm": False},
        ]
        prompt_events = {
            "pe_1": {"trigger_signal": "scream_panic"},
            "pe_2": {"trigger_signal": "scream_panic"},
        }
        clips = [
            {"id": "c_allow", "feedback_id": "fb_1", "user_id": "u_allow", "duration_ms": 1500, "sample_rate_hz": 16000, "clip_sha256": "aaa"},
            {"id": "c_revoked", "feedback_id": "fb_2", "user_id": "u_revoked", "duration_ms": 1500, "sample_rate_hz": 16000, "clip_sha256": "bbb"},
            {"id": "c_missing", "feedback_id": "fb_3", "user_id": "u_missing", "duration_ms": 1500, "sample_rate_hz": 16000, "clip_sha256": "ccc"},
        ]

        out = extract_consented_feedback_dataset(consents, feedback_entries, clips, prompt_events)
        self.assertEqual(out["included_count"], 1)
        self.assertEqual(out["excluded_unconsented_count"], 2)
        self.assertEqual(out["records"][0]["clip_id"], "c_allow")
        self.assertEqual(out["records"][0]["target_label"], "hard_negative")
        self.assertEqual(out["records"][0]["is_distress"], "0")

    def test_v2_hindi_hinglish_keyword_scaffold_passes_model_contract_v2(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            m_path = os.path.join(tmpdir, "v2_kw.tflite")
            j_path = os.path.join(tmpdir, "v2_kw.json")
            build_v2_keyword_scaffold(m_path, j_path, window_samples=32000)

            ok, report = verify_model_against_manifest(m_path, j_path, strict=False)
            self.assertTrue(ok, msg=f"Verification errors: {report.get('errors')}")
            self.assertEqual(len(report["sample_output"]), 4)
            self.assertFalse(any(op.startswith("Flex") for op in report["operators"]))


if __name__ == "__main__":
    unittest.main()
