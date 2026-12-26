import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get/get.dart';
import 'package:fuckzju/model/scholar.dart';
import 'package:fuckzju/utils/utils.dart';

class ZjuCredentials {
  final String username;
  final String password;

  const ZjuCredentials(this.username, this.password);
}

/// 统一账号中心：浙大统一身份认证 + 智慧树账号都从这里读写。
class AccountService {
  static const String zjuUsernameKey = 'username';
  static const String zjuPasswordKey = 'password';
  static const String zhsUsernameKey = 'zhs_username';
  static const String zhsPasswordKey = 'zhs_password';

  static final AccountService instance = AccountService._();

  final FlutterSecureStorage _storage;
  AccountService._([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  Future<ZjuCredentials> loadZju() async {
    final u =
        await _storage.read(key: zjuUsernameKey, iOptions: secureStorageIOSOptions) ??
            '';
    final p =
        await _storage.read(key: zjuPasswordKey, iOptions: secureStorageIOSOptions) ??
            '';
    return ZjuCredentials(u, p);
  }

  Future<void> saveZju(String username, String password) async {
    await _storage.write(
        key: zjuUsernameKey, value: username, iOptions: secureStorageIOSOptions);
    await _storage.write(
        key: zjuPasswordKey, value: password, iOptions: secureStorageIOSOptions);
    try {
      final scholar = Get.find<Rx<Scholar>>(tag: 'scholar');
      scholar.update((s) {
        s?.username = username;
        s?.password = password;
      });
    } catch (_) {}
  }

  Future<ZjuCredentials> loadZhs() async {
    final u = await _storage.read(
            key: zhsUsernameKey, iOptions: secureStorageIOSOptions) ??
        '';
    final p = await _storage.read(
            key: zhsPasswordKey, iOptions: secureStorageIOSOptions) ??
        '';
    return ZjuCredentials(u, p);
  }

  Future<void> saveZhs(String username, String password) async {
    await _storage.write(
        key: zhsUsernameKey, value: username, iOptions: secureStorageIOSOptions);
    await _storage.write(
        key: zhsPasswordKey, value: password, iOptions: secureStorageIOSOptions);
  }

}
