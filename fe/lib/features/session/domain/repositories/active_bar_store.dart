/// Remembers which venue a business user last worked in, so a reload (or a
/// return from an external redirect such as Mercado Pago's authorization)
/// reopens that venue instead of the first one in the list.
abstract class ActiveBarStore {
  Future<int?> read(int userId);
  Future<void> write(int userId, int barId);
}
