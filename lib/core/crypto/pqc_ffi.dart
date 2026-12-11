import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Generated C-ABI constants matching `native/whysignage_pqc_ffi/include/whysignage_pqc_ffi.h`.
const int wsEd25519PkLen = 32;
const int wsEd25519SeedLen = 32;
const int wsEd25519SigLen = 64;
const int wsMldsa65PkLen = 1952;
const int wsMldsa65SeedLen = 32;
const int wsMldsa65SigLen = 3309;

const int wsHybridPkLen = wsEd25519PkLen + wsMldsa65PkLen; // 1984
const int wsHybridSkLen = wsEd25519SeedLen + wsMldsa65SeedLen; // 64
const int wsHybridSigLen = wsEd25519SigLen + wsMldsa65SigLen; // 3373

typedef _WsPqcKeygenNative = Int32 Function(
  Pointer<Uint8> outPk,
  Size outPkLen,
  Pointer<Uint8> outSk,
  Size outSkLen,
);
typedef _WsPqcKeygenDart = int Function(
  Pointer<Uint8> outPk,
  int outPkLen,
  Pointer<Uint8> outSk,
  int outSkLen,
);

typedef _WsPqcKeygenFromSeedsNative = Int32 Function(
  Pointer<Uint8> skSeed64,
  Size skSeedLen,
  Pointer<Uint8> outPk,
  Size outPkLen,
);
typedef _WsPqcKeygenFromSeedsDart = int Function(
  Pointer<Uint8> skSeed64,
  int skSeedLen,
  Pointer<Uint8> outPk,
  int outPkLen,
);

typedef _WsPqcSignHybridNative = Int32 Function(
  Pointer<Uint8> sk,
  Size skLen,
  Pointer<Uint8> ctx,
  Size ctxLen,
  Pointer<Uint8> msg,
  Size msgLen,
  Pointer<Pointer<Uint8>> outSig,
  Pointer<Size> outSigLen,
);
typedef _WsPqcSignHybridDart = int Function(
  Pointer<Uint8> sk,
  int skLen,
  Pointer<Uint8> ctx,
  int ctxLen,
  Pointer<Uint8> msg,
  int msgLen,
  Pointer<Pointer<Uint8>> outSig,
  Pointer<Size> outSigLen,
);

typedef _WsPqcVerifyHybridNative = Int32 Function(
  Pointer<Uint8> pk,
  Size pkLen,
  Pointer<Uint8> ctx,
  Size ctxLen,
  Pointer<Uint8> msg,
  Size msgLen,
  Pointer<Uint8> sig,
  Size sigLen,
);
typedef _WsPqcVerifyHybridDart = int Function(
  Pointer<Uint8> pk,
  int pkLen,
  Pointer<Uint8> ctx,
  int ctxLen,
  Pointer<Uint8> msg,
  int msgLen,
  Pointer<Uint8> sig,
  int sigLen,
);

typedef _WsPqcFreeNative = Void Function(Pointer<Uint8> ptr, Size len);
typedef _WsPqcFreeDart = void Function(Pointer<Uint8> ptr, int len);

class HybridKeypairBytes {
  /// Combined public key: `ed25519_pk(32) || mldsa65_pk(1952)` (1984 bytes).
  final Uint8List publicKey;

  /// Combined seed secret key: `ed25519_seed(32) || mldsa65_seed(32)` (64 bytes).
  final Uint8List secretKey;

  const HybridKeypairBytes({
    required this.publicKey,
    required this.secretKey,
  });

  Uint8List get ed25519PublicKey =>
      Uint8List.sublistView(publicKey, 0, wsEd25519PkLen);
  Uint8List get mldsa65PublicKey =>
      Uint8List.sublistView(publicKey, wsEd25519PkLen, wsHybridPkLen);

  Uint8List get ed25519Seed =>
      Uint8List.sublistView(secretKey, 0, wsEd25519SeedLen);
  Uint8List get mldsa65Seed =>
      Uint8List.sublistView(secretKey, wsEd25519SeedLen, wsHybridSkLen);
}

class PqcFfiException implements Exception {
  final String message;
  const PqcFfiException(this.message);

  @override
  String toString() => 'PqcFfiException: $message';
}

/// Safe `dart:ffi` wrapper over the Rust `whysignage_pqc_ffi` shared library
/// (`ed25519-dalek` + FIPS 204 `fips204::ml_dsa_65`).
class PqcFfiBindings {
  static PqcFfiBindings? _cachedInstance;
  static bool _attemptedLoad = false;

  final DynamicLibrary _lib;
  late final _WsPqcKeygenDart _keygen = _lib
      .lookup<NativeFunction<_WsPqcKeygenNative>>('ws_pqc_keygen')
      .asFunction();
  late final _WsPqcKeygenFromSeedsDart _keygenFromSeeds = _lib
      .lookup<NativeFunction<_WsPqcKeygenFromSeedsNative>>(
          'ws_pqc_keygen_from_seeds')
      .asFunction();
  late final _WsPqcSignHybridDart _signHybrid = _lib
      .lookup<NativeFunction<_WsPqcSignHybridNative>>('ws_pqc_sign_hybrid')
      .asFunction();
  late final _WsPqcVerifyHybridDart _verifyHybrid = _lib
      .lookup<NativeFunction<_WsPqcVerifyHybridNative>>('ws_pqc_verify_hybrid')
      .asFunction();
  late final _WsPqcFreeDart _free = _lib
      .lookup<NativeFunction<_WsPqcFreeNative>>('ws_pqc_free')
      .asFunction();

  PqcFfiBindings._(this._lib);

  factory PqcFfiBindings.fromPath(String libraryPath) {
    return PqcFfiBindings._(DynamicLibrary.open(libraryPath));
  }

  static PqcFfiBindings get instance {
    final loaded = tryLoad();
    if (loaded == null) {
      throw const PqcFfiException(
        'Native library whysignage_pqc_ffi could not be located. '
        'Build native/whysignage_pqc_ffi or set WHYSIGNAGE_PQC_FFI_PATH.',
      );
    }
    return loaded;
  }

  static const bool isReleaseBuild = bool.fromEnvironment('dart.vm.product');

  static bool get isAvailable => tryLoad() != null;

  static void resetCacheForTest() {
    _cachedInstance = null;
    _attemptedLoad = false;
  }

  static PqcFfiBindings? tryLoad({String? overridePath}) {
    if (overridePath != null && overridePath.isNotEmpty) {
      final lib = DynamicLibrary.open(overridePath);
      _assertRequiredSymbols(lib);
      return PqcFfiBindings._(lib);
    }
    if (_attemptedLoad) {
      return _cachedInstance;
    }
    _attemptedLoad = true;
    for (final candidate in _candidateLibraryNames()) {
      try {
        final DynamicLibrary lib;
        if (candidate == '__PROCESS__') {
          lib = DynamicLibrary.process();
        } else if (candidate == '__EXECUTABLE__') {
          lib = DynamicLibrary.executable();
        } else if (candidate.startsWith('__SYSTEM__:')) {
          lib = DynamicLibrary.open(candidate.substring('__SYSTEM__:'.length));
        } else {
          lib = DynamicLibrary.open(candidate);
        }
        _assertRequiredSymbols(lib);
        _cachedInstance = PqcFfiBindings._(lib);
        return _cachedInstance;
      } catch (_) {
        // Try next candidate
      }
    }
    return null;
  }

  static void _assertRequiredSymbols(DynamicLibrary lib) {
    // Eagerly probe C-ABI symbols so DynamicLibrary.process() only succeeds
    // when the Rust whysignage_pqc_ffi archive is genuinely linked into the app.
    lib.lookup<NativeFunction<_WsPqcKeygenNative>>('ws_pqc_keygen');
    lib.lookup<NativeFunction<_WsPqcVerifyHybridNative>>('ws_pqc_verify_hybrid');
  }

  static List<String> _candidateLibraryNames() {
    return candidatePathsForMode(
      isRelease: isReleaseBuild,
      os: Platform.operatingSystem,
      resolvedExecutable: Platform.resolvedExecutable,
      environment: Platform.environment,
      currentDir: Directory.current,
    );
  }

  /// Computes native library load candidates for the given build mode & OS.
  /// In release builds (`isRelease == true`), environment overrides and CWD
  /// parent-directory walks (`native/.../target/...`) are strictly disabled so
  /// only trusted signed app-bundle / process locations can be loaded.
  static List<String> candidatePathsForMode({
    required bool isRelease,
    required String os,
    required String resolvedExecutable,
    Map<String, String>? environment,
    Directory? currentDir,
  }) {
    final isMacOS = os == 'macos';
    final isIOS = os == 'ios';
    final isAndroid = os == 'android';
    final isWindows = os == 'windows';
    final isLinux = os == 'linux';

    final String libFileName;
    if (isMacOS || isIOS) {
      libFileName = 'libwhysignage_pqc_ffi.dylib';
    } else if (isWindows) {
      libFileName = 'whysignage_pqc_ffi.dll';
    } else {
      libFileName = 'libwhysignage_pqc_ffi.so';
    }

    final sep = isWindows ? r'\' : '/';
    final exeDir = File(resolvedExecutable).parent.path;
    final candidates = <String>[];

    if (!isRelease) {
      final envPath = environment?['WHYSIGNAGE_PQC_FFI_PATH']?.trim();
      if (envPath != null && envPath.isNotEmpty) {
        candidates.add(envPath);
      }
    }

    if (isIOS) {
      candidates.add('__PROCESS__');
      candidates.add('__EXECUTABLE__');
    } else if (isMacOS) {
      candidates.add('__PROCESS__');
      candidates.add(
          '$exeDir$sep..${sep}Frameworks${sep}whysignage_pqc_ffi.framework${sep}whysignage_pqc_ffi');
      candidates.add('$exeDir$sep..${sep}Frameworks$sep$libFileName');
      candidates.add('$exeDir$sep$libFileName');
    } else if (isAndroid) {
      // Android Bionic linker loads strictly from the signed APK's lib/<abi>/ namespace.
      candidates.add('__SYSTEM__:$libFileName');
    } else if (isLinux) {
      candidates.add('$exeDir${sep}lib$sep$libFileName');
      candidates.add('$exeDir$sep$libFileName');
    } else if (isWindows) {
      candidates.add('$exeDir$sep$libFileName');
    } else {
      candidates.add('$exeDir$sep$libFileName');
    }

    if (!isRelease) {
      // Debug / `flutter test` only: walk up from CWD to locate Cargo build output.
      var dir = currentDir ?? Directory.current;
      for (var i = 0; i < 4; i++) {
        final rel =
            '${dir.path}${sep}native${sep}whysignage_pqc_ffi${sep}target${sep}release$sep$libFileName';
        final dbg =
            '${dir.path}${sep}native${sep}whysignage_pqc_ffi${sep}target${sep}debug$sep$libFileName';
        if (File(rel).existsSync()) candidates.add(rel);
        if (File(dbg).existsSync()) candidates.add(dbg);
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
      candidates.add('__SYSTEM__:$libFileName');
    }

    return candidates.toSet().toList();
  }

  HybridKeypairBytes keygen() {
    final pkPtr = calloc<Uint8>(wsHybridPkLen);
    final skPtr = calloc<Uint8>(wsHybridSkLen);
    try {
      final rc = _keygen(pkPtr, wsHybridPkLen, skPtr, wsHybridSkLen);
      if (rc != 0) {
        throw PqcFfiException('ws_pqc_keygen failed with code $rc');
      }
      return HybridKeypairBytes(
        publicKey: Uint8List.fromList(pkPtr.asTypedList(wsHybridPkLen)),
        secretKey: Uint8List.fromList(skPtr.asTypedList(wsHybridSkLen)),
      );
    } finally {
      calloc.free(pkPtr);
      calloc.free(skPtr);
    }
  }

  Uint8List keygenFromSeeds(List<int> seed64) {
    if (seed64.length != wsHybridSkLen) {
      throw PqcFfiException(
          'Expected $wsHybridSkLen-byte hybrid seed, got ${seed64.length}');
    }
    final seedPtr = calloc<Uint8>(wsHybridSkLen);
    final pkPtr = calloc<Uint8>(wsHybridPkLen);
    try {
      seedPtr.asTypedList(wsHybridSkLen).setAll(0, seed64);
      final rc =
          _keygenFromSeeds(seedPtr, wsHybridSkLen, pkPtr, wsHybridPkLen);
      if (rc != 0) {
        throw PqcFfiException(
            'ws_pqc_keygen_from_seeds failed with code $rc');
      }
      return Uint8List.fromList(pkPtr.asTypedList(wsHybridPkLen));
    } finally {
      calloc.free(seedPtr);
      calloc.free(pkPtr);
    }
  }

  Uint8List signHybrid({
    required List<int> secretKey64,
    required List<int> domainCtx,
    required List<int> message,
  }) {
    if (secretKey64.length != wsHybridSkLen) {
      throw PqcFfiException(
          'Expected $wsHybridSkLen-byte hybrid secret key, got ${secretKey64.length}');
    }
    final skPtr = calloc<Uint8>(wsHybridSkLen);
    final ctxPtr = calloc<Uint8>(domainCtx.isEmpty ? 1 : domainCtx.length);
    final msgPtr = calloc<Uint8>(message.isEmpty ? 1 : message.length);
    final outSigPtr = calloc<Pointer<Uint8>>();
    final outSigLenPtr = calloc<Size>();
    Pointer<Uint8> rustAllocatedSig = nullptr;
    var rustAllocatedLen = 0;
    try {
      skPtr.asTypedList(wsHybridSkLen).setAll(0, secretKey64);
      if (domainCtx.isNotEmpty) {
        ctxPtr.asTypedList(domainCtx.length).setAll(0, domainCtx);
      }
      if (message.isNotEmpty) {
        msgPtr.asTypedList(message.length).setAll(0, message);
      }
      final rc = _signHybrid(
        skPtr,
        wsHybridSkLen,
        ctxPtr,
        domainCtx.length,
        msgPtr,
        message.length,
        outSigPtr,
        outSigLenPtr,
      );
      rustAllocatedSig = outSigPtr.value;
      rustAllocatedLen = outSigLenPtr.value;
      if (rc != 0 || rustAllocatedSig == nullptr || rustAllocatedLen <= 0) {
        throw PqcFfiException('ws_pqc_sign_hybrid failed with code $rc');
      }
      return Uint8List.fromList(
          rustAllocatedSig.asTypedList(rustAllocatedLen));
    } finally {
      if (rustAllocatedSig != nullptr && rustAllocatedLen > 0) {
        _free(rustAllocatedSig, rustAllocatedLen);
      }
      calloc.free(skPtr);
      calloc.free(ctxPtr);
      calloc.free(msgPtr);
      calloc.free(outSigPtr);
      calloc.free(outSigLenPtr);
    }
  }

  /// Verifies BOTH Ed25519 AND ML-DSA-65 signatures (logical AND).
  bool verifyHybrid({
    required List<int> publicKey1984,
    required List<int> domainCtx,
    required List<int> message,
    required List<int> signature3373,
  }) {
    if (publicKey1984.length != wsHybridPkLen ||
        signature3373.length != wsHybridSigLen) {
      return false;
    }
    final pkPtr = calloc<Uint8>(wsHybridPkLen);
    final ctxPtr = calloc<Uint8>(domainCtx.isEmpty ? 1 : domainCtx.length);
    final msgPtr = calloc<Uint8>(message.isEmpty ? 1 : message.length);
    final sigPtr = calloc<Uint8>(wsHybridSigLen);
    try {
      pkPtr.asTypedList(wsHybridPkLen).setAll(0, publicKey1984);
      if (domainCtx.isNotEmpty) {
        ctxPtr.asTypedList(domainCtx.length).setAll(0, domainCtx);
      }
      if (message.isNotEmpty) {
        msgPtr.asTypedList(message.length).setAll(0, message);
      }
      sigPtr.asTypedList(wsHybridSigLen).setAll(0, signature3373);
      final rc = _verifyHybrid(
        pkPtr,
        wsHybridPkLen,
        ctxPtr,
        domainCtx.length,
        msgPtr,
        message.length,
        sigPtr,
        wsHybridSigLen,
      );
      return rc == 1;
    } finally {
      calloc.free(pkPtr);
      calloc.free(ctxPtr);
      calloc.free(msgPtr);
      calloc.free(sigPtr);
    }
  }
}
