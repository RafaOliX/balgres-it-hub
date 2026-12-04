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

/// Ventana de la pestaña Logs, en horas: 24 / 168 / 720.
final logsHorasProvider = StateProvider<int>((_) => 24);

/// Texto de búsqueda (IP o dominio).
final logsFiltroProvider = StateProvider<String>((_) => '');

final logsResumenProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) {
  return ref.watch(proxyApiProvider).getLogsResumen(ref.watch(logsHorasProvider), motivo: ref.watch(logsMotivoProvider));
});

final bloqueosProvider = FutureProvider.autoDispose<List<Bloqueo>>((ref) {
  return ref.watch(proxyApiProvider).getBloqueos(
        horas: ref.watch(logsHorasProvider),
        q: ref.watch(logsFiltroProvider),
        motivo: ref.watch(logsMotivoProvider),
      );
});

/// Qué bloqueos mostrar: 'hub' (los explica una regla del hub), 'ajeno' o 'todos'.
final logsMotivoProvider = StateProvider<String>((_) => 'hub');

/// Pestaña Navegación: filtro de texto y equipo (IP) seleccionado.
final navFiltroProvider = StateProvider<String>((_) => '');
final navIpProvider = StateProvider<String?>((_) => null);

final visitasEquiposProvider = FutureProvider.autoDispose<List<VisitaEquipo>>((ref) {
  return ref.watch(proxyApiProvider).getVisitasEquipos(
        horas: ref.watch(logsHorasProvider),
        q: ref.watch(navFiltroProvider),
      );
});

final visitasProvider = FutureProvider.autoDispose<List<Visita>>((ref) {
  return ref.watch(proxyApiProvider).getVisitas(
        horas: ref.watch(logsHorasProvider),
        q: ref.watch(navFiltroProvider),
        ip: ref.watch(navIpProvider),
      );
});
