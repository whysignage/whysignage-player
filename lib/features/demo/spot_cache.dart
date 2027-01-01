import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Public marketing asset only. No account headers, cookies or redirects.
class SpotCache {
  static const digest =
      '9bac6127638d5644e32c8561f0ae19d45c1c09fc929d6b2e43679b8ca12dbd5c';
  static const size = 3127514;
  static final source = Uri.https(
    'whysignage.com',
    '/media/demo/this-easy-en-9bac6127638d.mp4',
  );
  final Directory? directory;
  final HttpClient _client = HttpClient()..autoUncompress = false;
  bool _closed = false;
  SpotCache({this.directory});
  void cancel() {
    _closed = true;
    _client.close(force: true);
  }

  void _check() {
    if (_closed) throw StateError('Closed');
  }

  Future<File> _file() async {
    final dir = directory ?? await getApplicationCacheDirectory();
    return File('${dir.path}/whysignage-demo/$digest.mp4');
  }

  Future<File?> cached() async {
    final file = await _file();
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() != size) {
      return null;
    }
    return (await sha256.bind(file.openRead()).first).toString() == digest
        ? file
        : null;
  }

  Future<File> download() async {
    _check();
    try {
      return await _receive().timeout(
        const Duration(seconds: 35),
        onTimeout: () {
          cancel();
          throw TimeoutException('Download timed out');
        },
      );
    } finally {
      cancel();
    }
  }

  Future<File> _receive() async {
    final request = await _client.getUrl(source);
    request.followRedirects = false;
    final response = await request.close();
    if (response.statusCode != 200 ||
        (response.contentLength >= 0 && response.contentLength != size)) {
      throw const FormatException('Unexpected response');
    }
    return save(response);
  }

  Future<File> save(Stream<List<int>> data) async {
    final bytes = BytesBuilder(copy: false);
    await for (final block in data) {
      _check();
      if (bytes.length + block.length > size) {
        throw const FormatException('Oversized clip');
      }
      bytes.add(block);
    }
    final raw = bytes.takeBytes();
    if (raw.length != size || sha256.convert(raw).toString() != digest) {
      throw const FormatException('Invalid clip');
    }
    final file = await _file();
    await file.parent.create(recursive: true);
    final temp = await file.parent.createTemp('pending-');
    try {
      final staging = File('${temp.path}/clip.mp4');
      await staging.writeAsBytes(raw, flush: true);
      _check();
      return await staging.rename(file.path);
    } finally {
      await temp.delete(recursive: true);
    }
  }
}
