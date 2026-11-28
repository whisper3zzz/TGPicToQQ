import 'package:tgpictoqq_core/tgpictoqq_core.dart';

class MemoryBotTokenStore implements BotTokenStore {
  MemoryBotTokenStore([this.value]);
  String? value;
  bool failRead = false, failSave = false, failForget = false;

  @override
  Future<String?> read() async {
    if (failRead) throw const TokenStoreException();
    return value;
  }

  @override
  Future<void> save(String token) async {
    if (failSave) throw const TokenStoreException();
    value = token;
  }

  @override
  Future<void> forget() async {
    if (failForget) throw const TokenStoreException();
    value = null;
  }
}
