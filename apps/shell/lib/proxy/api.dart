import 'package:balgres_it_ui/balgres_it_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const String _apiRoot =
    String.fromEnvironment('API_BASE', defaultValue: '/api');
const String kHubBaseUrl = '$_apiRoot/herramientas/proxy';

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

class GrupoListaRef {
  final int id;
  final String name;
  const GrupoListaRef({required this.id, required this.name});
  factory GrupoListaRef.fromJson(Map<String, dynamic> j) =>
      GrupoListaRef(id: j['id'] as int, name: (j['name'] ?? '').toString());
}

class Equipo {
  final String ref;
  final String name;
  final String? ip;
  final int? employeeId;
  final String? employeeName;
  final int? grupoId;
  final String? category;

  const Equipo({
    required this.ref,
    required this.name,
    this.ip,
    this.employeeId,
    this.employeeName,
    this.grupoId,
    this.category,
  });

  factory Equipo.fromJson(Map<String, dynamic> j) => Equipo(
        ref: (j['tag'] ?? '').toString(),
        name: (j['equipo'] ?? j['tag'] ?? '').toString(),
        ip: j['ip'] as String?,
        employeeId: j['employee_id'] as int?,
        employeeName: (j['employee_name'] ?? j['responsable']) as String?,
        grupoId: j['grupo_id'] as int?,
        category: j['category'] as String?,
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
        if (e.response?.statusCode == 401 && AuthSession.token != null) {
          AuthSession.onUnauthorized?.call();
        }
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

  Future<Lista> editarLista(int listaId, String name) async {
    final r = await _dio.put('/listas/$listaId', data: {'name': name});
    return Lista.fromJson(r.data as Map<String, dynamic>);
  }

  Future<void> borrarLista(int listaId) async {
    await _dio.delete('/listas/$listaId');
  }

  Future<Lista> addDominios(int listaId, List<String> domains) async {
    final r = await _dio.post('/listas/$listaId/dominios',
        data: {'domains': domains});
    return Lista.fromJson(r.data as Map<String, dynamic>);
  }

    /// El backend espera el dominio como query param.
  Future<void> removeDominio(int listaId, String domain) async {
    await _dio.delete(
      '/listas/$listaId/dominios',
      queryParameters: {'domain': domain},
    );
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

  Future<Grupo> editarGrupo(
      int gid, String name, String policy, List<int> listaIds) async {
    final r = await _dio.put('/grupos/$gid', data: {
      'name': name,
      'policy': policy,
      'lista_ids': listaIds,
    });
    return Grupo.fromJson(r.data as Map<String, dynamic>);
  }

  Future<void> borrarGrupo(int gid) async {
    await _dio.delete('/grupos/$gid');
  }

  // Equipos
  Future<List<Equipo>> getEquipos() async {
    final r = await _dio.get('/equipos');
    return (r.data as List)
        .map((e) => Equipo.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<void> asignarEquipo(String ref, int grupoId) async {
    await _dio.put('/asignaciones', data: {
      'kind': 'equipo',
      'ref': ref,
      'grupo_id': grupoId,
    });
  }

  Future<void> asignarEquipoLote(List<String> refs, int grupoId) async {
    await _dio.post('/asignaciones/lote', data: {
      'kind': 'equipo',
      'refs': refs,
      'grupo_id': grupoId,
    });
  }

  Future<void> quitarEquipoDeGrupo(String ref) async {
    await _dio.put('/asignaciones', data: {
      'kind': 'equipo',
      'ref': ref,
      'grupo_id': null,
    });
  }
}

final proxyApiProvider = Provider<ProxyApi>((ref) => ProxyApi());
