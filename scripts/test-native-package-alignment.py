import importlib.util
import pathlib
import struct
import tempfile
import unittest
import zipfile
spec = importlib.util.spec_from_file_location("alignment", pathlib.Path(__file__).with_name("check-android-native-alignment.py"))
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

def fixture(align, machine=183):
    data = bytearray(120)
    data[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<HH", data, 16, 3, machine)
    struct.pack_into("<Q", data, 32, 64)
    struct.pack_into("<HH", data, 54, 56, 1)
    struct.pack_into("<IIQQQQQQ", data, 64, 1, 5, 0, 0, 0, 120, 120, align)
    return bytes(data)

class Tests(unittest.TestCase):
    def test_segment_alignment(self):
        with tempfile.TemporaryDirectory() as root:
            for align, expected in ((4096, True), (16384, False)):
                p = pathlib.Path(root) / f"fixture-{align}.aab"
                with zipfile.ZipFile(p, "w") as z:
                    z.writestr("base/lib/arm64-v8a/libfixture.so", fixture(align))
                libs, issues = mod.inspect(p)
                self.assertEqual(len(libs), 1)
                self.assertEqual(bool(issues), expected)
    def test_apk_zip_alignment(self):
        with tempfile.TemporaryDirectory() as root:
            p = pathlib.Path(root) / "fixture.apk"
            with zipfile.ZipFile(p, "w", compression=zipfile.ZIP_STORED) as z:
                z.writestr("lib/arm64-v8a/libfixture.so", fixture(16384))
            _, issues = mod.inspect(p)
            self.assertTrue(any("ZIP entry" in i for i in issues))
    def test_wrong_machine_and_missing_arm64(self):
        with tempfile.TemporaryDirectory() as root:
            p = pathlib.Path(root) / "fixture.aab"
            with zipfile.ZipFile(p, "w") as z:
                z.writestr("base/lib/arm64-v8a/libbad.so", fixture(16384, 62))
            _, issues = mod.inspect(p)
            self.assertTrue(any("machine" in i for i in issues))
            with zipfile.ZipFile(p, "w") as z:
                z.writestr("base/lib/x86_64/libfixture.so", fixture(16384, 62))
            _, issues = mod.inspect(p)
            self.assertTrue(any("arm64" in i for i in issues))
if __name__ == "__main__":
    unittest.main()
