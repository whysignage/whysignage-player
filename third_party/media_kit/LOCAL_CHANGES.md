# media_kit 1.2.6

The runtime Dart source, assets, pubspec and MIT license are from the
[media_kit 1.2.6 package](https://pub.dev/packages/media_kit/versions/1.2.6).
The original archive SHA-256 is
`ae9e79597500c7ad6083a3c7b7b7544ddabfceacce7ae5c9709b0ec16a5d6643`.

The local change in `initializer.dart` selects the package's existing event
isolate on Android ARMv7. A Chromecast with Google TV HD crashed at the
indirect call to the native wakeup callback in `libmpv`. The isolate reads
those events through `mpv_wait_event`. The same policy handles player creation
and disposal. The override can be removed when the published dependency
supports the isolated event loop on this ABI.
