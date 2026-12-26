import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart' as pc;

String md5Hex(String input) =>
    crypto.md5.convert(utf8.encode(input)).toString();

Uint8List _padPkcs7(List<int> data) {
  final pad = 16 - (data.length % 16);
  final out = Uint8List(data.length + pad);
  out.setRange(0, data.length, data);
  out.fillRange(data.length, out.length, pad);
  return out;
}

Uint8List _unpadPkcs7(Uint8List data) {
  if (data.isEmpty) return data;
  final pad = data.last;
  if (pad <= 0 || pad > 16 || pad > data.length) return data;
  return Uint8List.sublistView(data, 0, data.length - pad);
}

Uint8List aesCbcEncrypt(List<int> key, List<int> iv, List<int> plain) {
  final input = _padPkcs7(plain);
  final cipher = pc.CBCBlockCipher(pc.AESEngine())
    ..init(
        true,
        pc.ParametersWithIV(
            pc.KeyParameter(Uint8List.fromList(key)), Uint8List.fromList(iv)));
  final out = Uint8List(input.length);
  for (var off = 0; off < input.length; off += 16) {
    cipher.processBlock(input, off, out, off);
  }
  return out;
}

Uint8List aesCbcDecrypt(List<int> key, List<int> iv, List<int> cipherText) {
  final input = Uint8List.fromList(cipherText);
  final cipher = pc.CBCBlockCipher(pc.AESEngine())
    ..init(
        false,
        pc.ParametersWithIV(
            pc.KeyParameter(Uint8List.fromList(key)), Uint8List.fromList(iv)));
  final out = Uint8List(input.length);
  for (var off = 0; off < input.length; off += 16) {
    cipher.processBlock(input, off, out, off);
  }
  return _unpadPkcs7(out);
}

String aesCbcEncryptBase64(String key, String iv, String plain) {
  final bytes = aesCbcEncrypt(
      utf8.encode(key), utf8.encode(iv), utf8.encode(plain));
  return base64Encode(bytes);
}

String aesCbcDecryptBase64(String key, String iv, String data) {
  final bytes = aesCbcDecrypt(
      utf8.encode(key), utf8.encode(iv), base64Decode(data));
  return utf8.decode(bytes);
}

Uint8List pbkdf2Sha256(
    List<int> password, List<int> salt, int iterations, int keyLength) {
  final derivator = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))
    ..init(pc.Pbkdf2Parameters(
        Uint8List.fromList(salt), iterations, keyLength));
  return derivator.process(Uint8List.fromList(password));
}

/// 浙大 CAS 的 RSAUtils.encryptedString 等价实现：小端字节序 + 零填充 + 裸 RSA。
String casRsaEncryptHex(String text, String modulusHex, String exponentHex) {
  final n = BigInt.parse(modulusHex, radix: 16);
  final e = BigInt.parse(exponentHex, radix: 16);
  final digits = (n.bitLength + 15) ~/ 16;
  final chunk = 2 * (digits - 1);
  final msg = <int>[for (final c in text.codeUnits) c & 0xff];
  while (msg.length % chunk != 0) {
    msg.add(0);
  }
  final out = <String>[];
  for (var off = 0; off < msg.length; off += chunk) {
    var m = BigInt.zero;
    for (var j = chunk - 1; j >= 0; j--) {
      m = (m << 8) | BigInt.from(msg[off + j]);
    }
    var h = m.modPow(e, n).toRadixString(16);
    final padLen = (4 - h.length % 4) % 4;
    if (padLen > 0) h = h.padLeft(h.length + padLen, '0');
    out.add(h);
  }
  return out.join(' ');
}
