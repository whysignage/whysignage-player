import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract class IdentityVault {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class PlatformIdentityVault implements IdentityVault {
  const PlatformIdentityVault();
  static const _channel = MethodChannel('whysignage/identity_vault');

  static bool get _native =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

  @override
  Future<String?> read(String key) async {
    if (_native) return _channel.invokeMethod<String>('read', {'key': key});
    if (Platform.isWindows) {
      final ciphertext = (await SharedPreferences.getInstance()).getString(
        'vault_dpapi_$key',
      );
      return ciphertext == null
          ? null
          : utf8.decode(_windowsCrypt(base64Decode(ciphertext), false));
    }
    final file = await _privateLinuxFile(key);
    return await file.exists() ? file.readAsString() : null;
  }

  @override
  Future<void> write(String key, String value) async {
    if (_native) {
      await _channel.invokeMethod<void>('write', {'key': key, 'value': value});
      return;
    }
    if (Platform.isWindows) {
      final encrypted = _windowsCrypt(utf8.encode(value), true);
      if (!await (await SharedPreferences.getInstance()).setString(
        'vault_dpapi_$key',
        base64Encode(encrypted),
      )) {
        throw StateError('Unable to persist protected identity');
      }
      return;
    }
    final target = await _privateLinuxFile(key);
    final tmp = await target.parent.createTemp('write-');
    try {
      await _requirePrivateMode(tmp.path, '700');
      final file = File('${tmp.path}/identity');
      await file.create(exclusive: true);
      await _requirePrivateMode(file.path, '600');
      await file.writeAsString(value, flush: true);
      await file.rename(target.path);
    } finally {
      await tmp.delete(recursive: true);
    }
  }

  Future<File> _privateLinuxFile(String key) async {
    if (!Platform.isLinux)
      throw UnsupportedError('No identity vault for this platform');
    // Appliance installs may not have a desktop Secret Service. Keep the
    // fallback in a private application directory, never in preferences.
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/private-identities');
    if (await FileSystemEntity.type(dir.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw StateError('Identity directory cannot be a symbolic link');
    }
    await dir.create(recursive: true);
    await _requirePrivateMode(dir.path, '700');
    final digest = sha256.convert(utf8.encode(key));
    final file = File('${dir.path}/$digest');
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw StateError('Identity path must be a regular file');
    }
    if (type == FileSystemEntityType.file)
      await _requirePrivateMode(file.path, '600');
    return file;
  }

  Future<void> _requirePrivateMode(String path, String mode) async {
    final result = await Process.run('/bin/chmod', [mode, path]);
    if (result.exitCode != 0)
      throw StateError('Unable to protect identity vault permissions');
  }
}

final class _DataBlob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> data;
}

typedef _WinCryptNative = Int32 Function(
  Pointer<_DataBlob>,
  Pointer<Void>,
  Pointer<_DataBlob>,
  Pointer<Void>,
  Pointer<Void>,
  Uint32,
  Pointer<_DataBlob>,
);
typedef _WinCryptDart = int Function(
  Pointer<_DataBlob>,
  Pointer<Void>,
  Pointer<_DataBlob>,
  Pointer<Void>,
  Pointer<Void>,
  int,
  Pointer<_DataBlob>,
);
typedef _WinFreeNative = Pointer<Void> Function(Pointer<Void>);
typedef _WinFreeDart = Pointer<Void> Function(Pointer<Void>);

Uint8List _windowsCrypt(List<int> input, bool encrypt) {
  final dll = DynamicLibrary.open('crypt32.dll');
  final crypt = dll.lookupFunction<_WinCryptNative, _WinCryptDart>(
    encrypt ? 'CryptProtectData' : 'CryptUnprotectData',
  );
  final localFree = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<_WinFreeNative, _WinFreeDart>('LocalFree');
  final inBlob = calloc<_DataBlob>();
  final outBlob = calloc<_DataBlob>();
  final inBytes = calloc<Uint8>(input.length);
  try {
    inBytes.asTypedList(input.length).setAll(0, input);
    inBlob.ref.length = input.length;
    inBlob.ref.data = inBytes;
    const uiForbidden = 1;
    if (crypt(
          inBlob,
          nullptr,
          nullptr,
          nullptr,
          nullptr,
          uiForbidden,
          outBlob,
        ) ==
        0) {
      throw StateError('Windows identity protection failed');
    }
    return Uint8List.fromList(outBlob.ref.data.asTypedList(outBlob.ref.length));
  } finally {
    inBytes.asTypedList(input.length).fillRange(0, input.length, 0);
    if (outBlob.ref.data != nullptr) {
      outBlob.ref.data
          .asTypedList(outBlob.ref.length)
          .fillRange(0, outBlob.ref.length, 0);
      localFree(outBlob.ref.data.cast<Void>());
    }
    calloc.free(inBytes);
    calloc.free(outBlob);
    calloc.free(inBlob);
  }
}
