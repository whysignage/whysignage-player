import 'package:whysignage_player/core/network/identity_vault.dart';

class MemoryIdentityVault implements IdentityVault {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}
