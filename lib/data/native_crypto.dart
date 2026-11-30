/// native 加密库（gs_crypto）FFI 封装。
///
/// 候选库按序探测（以首个含 `gsc_selftest` 符号者为准，结果缓存）：
/// 1. 环境变量 GS_CRYPTO_LIB 指定的路径（测试/工具可覆盖）；
/// 2. macOS/iOS：进程内符号（静态链接场景）→ gs_crypto.framework（pod 动态框架）；
/// 3. Android：libgs_crypto.so；Windows：gs_crypto.dll；
/// 4. host（dart CLI / flutter test）：仓库内 native/build/ 构建产物。
///
/// 密钥永不经过 Dart 层：Dart 只传 salt 与密文/明文缓冲区。
library;

import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'gspk_format.dart';

typedef _GscEncryptNative = Int32 Function(
    Pointer<Uint8> salt, Pointer<Uint8> plain, Uint32 plainLen, Pointer<Uint8> out);
typedef _GscEncryptDart = int Function(
    Pointer<Uint8> salt, Pointer<Uint8> plain, int plainLen, Pointer<Uint8> out);
typedef _GscDecryptNative = Int32 Function(
    Pointer<Uint8> salt, Pointer<Uint8> input, Uint32 inLen, Pointer<Uint8> out);
typedef _GscDecryptDart = int Function(
    Pointer<Uint8> salt, Pointer<Uint8> input, int inLen, Pointer<Uint8> out);
typedef _GscSelftestNative = Int32 Function();
typedef _GscSelftestDart = int Function();

class NativeCrypto {
  NativeCrypto._();

  static const String _probeSymbol = 'gsc_selftest';

  static DynamicLibrary? _resolved;

  /// 候选库工厂：按平台优先级排列，全部惰性（open 失败也走 fallback）。
  static Iterable<DynamicLibrary Function()> _candidateMakers() sync* {
    final env = Platform.environment['GS_CRYPTO_LIB'];
    final sep = Platform.pathSeparator;
    if (env != null && env.isNotEmpty) {
      yield () => DynamicLibrary.open(env);
    }
    if (Platform.isMacOS || Platform.isIOS) {
      yield DynamicLibrary.process;
      yield () => DynamicLibrary.open('gs_crypto.framework/gs_crypto');
    }
    if (Platform.isAndroid) {
      yield () => DynamicLibrary.open('libgs_crypto.so');
    }
    if (Platform.isWindows) {
      yield () => DynamicLibrary.open('gs_crypto.dll');
    }
    // host（dart CLI / flutter test）：native/build.sh 的产物
    if (Platform.isMacOS) {
      yield () => DynamicLibrary.open('native${sep}build${sep}libgs_crypto.dylib');
    } else if (Platform.isLinux) {
      yield () => DynamicLibrary.open('native${sep}build${sep}libgs_crypto.so');
    } else if (Platform.isWindows) {
      yield () => DynamicLibrary.open('native${sep}build${sep}gs_crypto.dll');
    }
  }

  static DynamicLibrary _lib() {
    final cached = _resolved;
    if (cached != null) return cached;
    final failures = <String>[];
    for (final make in _candidateMakers()) {
      try {
        final lib = make();
        lib.lookup<NativeFunction<Void Function()>>(_probeSymbol);
        _resolved = lib;
        return lib;
      } catch (e) {
        failures.add(e.toString());
      }
    }
    throw StateError('gs_crypto 库未找到或缺少符号:\n${failures.join('\n')}');
  }

  static final _GscEncryptDart _encrypt = _lib()
      .lookupFunction<_GscEncryptNative, _GscEncryptDart>('gsc_encrypt');
  static final _GscDecryptDart _decrypt = _lib()
      .lookupFunction<_GscDecryptNative, _GscDecryptDart>('gsc_decrypt');
  static final _GscSelftestDart _selftest = _lib()
      .lookupFunction<_GscSelftestNative, _GscSelftestDart>('gsc_selftest');

  /// NIST/RFC 向量自检（单元测试与启动诊断用）。
  static bool selfTest() => _selftest() == 1;

  /// 加密：返回 [nonce][ct][tag]（长度 = plain.length + [Gspk.blobOverhead]）。
  static Uint8List encrypt(Uint8List salt, Uint8List plain) {
    if (salt.length != Gspk.headerSizeV2 - Gspk.headerSizeV1) {
      throw ArgumentError('salt 长度必须为 16');
    }
    final outLen = plain.length + Gspk.blobOverhead;
    final saltP = calloc<Uint8>(salt.length);
    final plainP = calloc<Uint8>(plain.length);
    final outP = calloc<Uint8>(outLen);
    try {
      saltP.asTypedList(salt.length).setAll(0, salt);
      plainP.asTypedList(plain.length).setAll(0, plain);
      final rc = _encrypt(saltP, plainP, plain.length, outP);
      if (rc != 0) throw StateError('gs_crypto: 加密失败 (rc=$rc)');
      return Uint8List.fromList(outP.asTypedList(outLen));
    } finally {
      calloc.free(saltP);
      calloc.free(plainP);
      calloc.free(outP);
    }
  }

  /// 解密：in = [nonce][ct][tag]；验签失败抛出。返回明文。
  static Uint8List decrypt(Uint8List salt, Uint8List blob) {
    if (blob.length <= Gspk.blobOverhead) {
      throw const FormatException('gs_crypto: blob 过小');
    }
    final outLen = blob.length - Gspk.blobOverhead;
    final saltP = calloc<Uint8>(salt.length);
    final inP = calloc<Uint8>(blob.length);
    final outP = calloc<Uint8>(outLen);
    try {
      saltP.asTypedList(salt.length).setAll(0, salt);
      inP.asTypedList(blob.length).setAll(0, blob);
      final rc = _decrypt(saltP, inP, blob.length, outP);
      if (rc != 0) {
        throw const FormatException('gs_crypto: 解密失败（密文损坏或验签不通过）');
      }
      return Uint8List.fromList(outP.asTypedList(outLen));
    } finally {
      calloc.free(saltP);
      calloc.free(inP);
      calloc.free(outP);
    }
  }
}
