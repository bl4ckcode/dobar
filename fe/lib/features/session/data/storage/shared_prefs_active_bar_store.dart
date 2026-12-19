import 'package:barz/features/session/domain/repositories/active_bar_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keyed by user so a shared browser never reopens another account's venue.
class SharedPrefsActiveBarStore implements ActiveBarStore {
  static String _key(int userId) => 'active_bar_id_$userId';

  @override
  Future<int?> read(int userId) async =>
      (await SharedPreferences.getInstance()).getInt(_key(userId));

  @override
  Future<void> write(int userId, int barId) async {
    await (await SharedPreferences.getInstance()).setInt(_key(userId), barId);
  }
}
