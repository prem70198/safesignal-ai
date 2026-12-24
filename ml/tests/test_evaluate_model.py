import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from evaluate_model import _run_self_test_fixtures, format_markdown_table


ROOT_ML = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SMOKE_MODEL = os.path.join(ROOT_ML, "artifacts", "safesignal_acoustic_smoketest.tflite")
SMOKE_MANIFEST = os.path.join(ROOT_ML, "artifacts", "model_manifest.smoketest.json")


class TestEvaluateModel(unittest.TestCase):
    def test_produces_stratified_results_table_for_tflite_model(self):
        res = _run_self_test_fixtures(SMOKE_MODEL, SMOKE_MANIFEST, threshold=0.30)
        self.assertIn("overall", res)
        self.assertIn("open_air", res["by_condition"])
        self.assertIn("pocket", res["by_condition"])
        self.assertIn("bag", res["by_condition"])
        self.assertIn("traffic_horn", res["by_category"])

        md = format_markdown_table(res)
        self.assertIn("| Overall | all |", md)
        self.assertIn("| Condition | pocket |", md)
        self.assertIn("| Category | traffic_horn |", md)
        self.assertGreaterEqual(res["overall"]["avg_latency_ms"], 0.0)


if __name__ == "__main__":
    unittest.main()
