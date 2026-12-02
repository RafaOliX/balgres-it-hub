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

/// Tab activa dentro de /herramientas/proxy: 0=Sitios, 1=Grupos, 2=Equipos.
final selectedProxyTabProvider = StateProvider<int>((_) => 0);

/// Si no es null, EquiposPage arranca con ese grupo preseleccionado en el
/// bulk bar y filtro "Sin grupo". Se limpia al consumirse.
final pendingGroupFilterProvider = StateProvider<int?>((_) => null);
