import 'package:jellyflix/services/database_service.dart';

class MemoryDatabase implements DatabaseService {
  final values = <String, dynamic>{};

  @override
  dynamic get(String key) => values[key];

  @override
  Future<void> put(String key, dynamic value) async => values[key] = value;

  @override
  dynamic getAll() => Map.of(values);

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
