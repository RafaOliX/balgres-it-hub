import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api.dart';

final listasProvider = FutureProvider.autoDispose<List<Lista>>((ref) {
  return ref.watch(proxyApiProvider).getListas();
});

final gruposProvider = FutureProvider.autoDispose<List<Grupo>>((ref) {
  return ref.watch(proxyApiProvider).getGrupos();
});

final equiposProvider = FutureProvider.autoDispose<List<Equipo>>((ref) {
  return ref.watch(proxyApiProvider).getEquipos();
});
