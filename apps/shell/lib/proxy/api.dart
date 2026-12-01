import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:balgres_it_ui/auth_session.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// Mismo --dart-define que usa main.dart. Los endpoints del proxy cuelgan de /herramientas/proxy.
const String _apiBase = String.fromEnvironment('API_BASE', defaultValue: '/api');
const String kHubBaseUrl = '$_apiBase/herramientas/proxy';

/// URL base del hub. Cambia el default si el shell se sirve desde el mismo
/// dominio que el hub (en ese caso, deja `defaultValue: '/api'`).
const String kHubBaseUrl = String.fromEnvironment(
  'HUB_URL',
  defaultValue: 'http://192.0.0.48:8092/api',
);

// ─────────────────────────── Modelos ───────────────────────────

class Lista {
  final int id;
  final String name;
  final String slug;
  final List<String> domains;
  final List<GrupoRef> grupos;

  const Lista({
    required this.id,
    required this.name,
    required this.slug,
    required this.domains,
    required this.grupos,
  });

  factory Lista.fromJson(Map<String, dynamic> j) => Lista(
        id: j['id'] as int,
        name: (j['name'] ?? '').toString(),
        slug: (j['slug'] ?? '').toString(),
        domains: ((j['domains'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(growable: false),
        grupos: ((j['grupos'] as List?) ?? const [])
            .map((e) => GrupoRef.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
      );
}

/// Referencia ligera a un grupo (id + name), tal como la embebe /listas.
class GrupoRef {
  final int id;
  final String name;
  const GrupoRef({required this.id, required this.name});

  factory GrupoRef.fromJson(Map<String, dynamic> j) =>
      GrupoRef(id: j['id'] as int, name: (j['name'] ?? '').toString());
}

class Grupo {
  final int id;
  final String name;
  final String policy;
  final List<GrupoListaRef> listas;
  final int? equiposCount;

  const Grupo({
    required this.id,
    required this.name,
    required this.policy,
    required this.listas,
    this.equiposCount,
  });

  factory Grupo.fromJson(Map<String, dynamic> j) => Grupo(
        id: j['id'] as int,
        name: (j['name'] ?? '').toString(),
        policy: (j['policy'] ?? 'estandar').toString(),
        listas: ((j['listas'] as List?) ?? const [])
            .map((e) => GrupoListaRef.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
        equiposCount: j['equipos_count'] as int?,
      );
}

/// Referencia ligera a una lista embebida en /grupos.
class GrupoListaRef {
  final int id;
  final String name;
  const GrupoListaRef({required this.id, required this.name});

  factory GrupoListaRef.fromJson(Map<String, dynamic> j) =>
      GrupoListaRef(id: j['id'] as int, name: (j['name'] ?? '').toString());
}

/// Equipo real: viene de _proxy_assets() en main.py.
/// Campos: tag, equipo, ip, employee_id, employee_name.
class Equipo {
  final String ref; // asset_tag
  final String name; // "Categoría Marca Modelo"
  final String? ip;
  final int? employeeId;
  final String? employeeName;

  const Equipo({
    required this.ref,
    required this.name,
    this.ip,
    this.employeeId,
    this.employeeName,
  });

  factory Equipo.fromJson(Map<String, dynamic> j) => Equipo(
        ref: (j['tag'] ?? '').toString(),
        name: (j['equipo'] ?? j['tag'] ?? '').toString(),
        ip: j['ip'] as String?,
        equiposCount: (j['equipos'] ?? j['equipos_count']) as int?,
        employeeName: (j['responsable'] ?? j['employee_name']) as String?,
      );
}

// ─────────────────────────── Cliente ───────────────────────────

class ProxyApi {
  final Dio _dio;

  ProxyApi({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: kHubBaseUrl,
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 30),
              headers: {'Content-Type': 'application/json'},
            )) {
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (o, h) {
        final t = AuthSession.token;
        if (t != null) o.headers['Authorization'] = 'Bearer $t';
        h.next(o);
      },
      onError: (e, h) {
        if (e.response?.statusCode == 401 && AuthSession.token != null) AuthSession.onUnauthorized?.call();
        h.next(e);
      },
    ));
  }
  // Listas
  Future<List<Lista>> getListas() async {
    final r = await _dio.get('/listas');
    return (r.data as List)
        .map((e) => Lista.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<Lista> crearLista(String name) async {
    final r = await _dio.post('/listas', data: {'name': name});
    return Lista.fromJson(r.data as Map<String, dynamic>);
  }

  Future<Lista> addDominios(int listaId, List<String> domains) async {
    final r = await _dio.post('/listas/$listaId/dominios',
        data: {'domains': domains});
    return Lista.fromJson(r.data as Map<String, dynamic>);
  }

  /// El backend real expone DELETE /listas/{lid}/dominios con body.
  
  Future<void> removeDominios(int listaId, List<String> domains) async {
    for (final d in domains) {
      await _dio.delete('/listas/$listaId/dominios', queryParameters: {'domain': d});
    }
  }

  // Grupos
  Future<List<Grupo>> getGrupos() async {
    final r = await _dio.get('/grupos');
    return (r.data as List)
        .map((e) => Grupo.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<Grupo> crearGrupo(String name, String policy, List<int> listaIds) async {
    final r = await _dio.post('/grupos', data: {
      'name': name,
      'policy': policy,
      'lista_ids': listaIds,
    });
    return Grupo.fromJson(r.data as Map<String, dynamic>);
  }

  // Equipos
  Future<List<Equipo>> getEquipos() async {
    final r = await _dio.get('/equipos');
    return (r.data as List)
        .map((e) => Equipo.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  // Asignaciones
  Future<void> asignarEquipo(String ref, int grupoId) async {
    await _dio.put('/asignaciones', data: {
      'kind': 'equipo',
      'ref': ref,
      'grupo_id': grupoId,
    });
  }

  /// Bulk real del backend. Es la ruta recomendada para N equipos.
  /// TODO: confirmar el shape exacto con:
  ///   sed -n '275,310p' modules/herramientas/backend/herramientas/proxy/router.py
  Future<void> asignarEquipoLote(List<String> refs, int grupoId) async {
    await _dio.post('/asignaciones/lote', data: {
      'kind': 'equipo',
      'refs': refs,
      'grupo_id': grupoId,
    });
  }
}

final proxyApiProvider = Provider<ProxyApi>((ref) => ProxyApi());
