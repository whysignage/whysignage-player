# WebView edge regression

Use a disposable app ID or simulator on Android (including TV), iOS, macOS, Windows or Linux.
Start `python3 -m http.server 51363 --bind 127.0.0.1 --directory tool/edge`.
On Android forward the device port with `adb reverse tcp:51363 tcp:51363` and remove it after the run.
Run `flutter run -t tool/edge_probe.dart` on the target. Capture both panels at native resolution in PNG.
Run `python3 tool/check_edges.py capture.png` with numpy and opencv-python installed.
Invalid panels or bright lines covering at least 75% of any side within three pixels fail.
This checks the test pattern only. It never samples customer content during playback.
