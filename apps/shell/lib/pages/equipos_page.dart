import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../proxy/api.dart';
import '../proxy/providers.dart';

const _kCategoriasComputadora = <String>{
  'computadora', 'pc', 'desktop', 'laptop', 'notebook',
  'servidor', 'server', 'all-in-one', 'aio',
};

bool _esComputadora(String? category) {
  if (category == null) return true;
  return _kCategoriasComputadora.contains(category.toLowerCase().trim());
}

class EquiposPage extends ConsumerStatefulWidget {
  const EquiposPage({super.key});
  @override
  ConsumerState<EquiposPage> createState() => _EquiposPageState();
}

class _EquiposPageState extends ConsumerState<EquiposPage> {
  final _selected = <String>{};
  int? _targetGrupoId;
  bool _busy = false;
  String _query = '';
  String _filtroGrupo = 'sin'; // 'sin' | 'con' | 'todos'

  @override
  void initState() {
    super.initState();
    // Si venimos de "Asignar equipos" de un grupo, precargamos el destino.
    final pending = ref.read(pendingGroupFilterProvider);
    if (pending != null) {
      _targetGrupoId = pending;
      _filtroGrupo = 'sin';
      Future.microtask(() =>
          ref.read(pendingGroupFilterProvider.notifier).state = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(equiposProvider);
    final gruposAsync = ref.watch(gruposProvider);
    final grupos = gruposAsync.maybeWhen(
        data: (g) => g, orElse: () => const <Grupo>[]);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Equipos'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Recargar',
            onPressed: () {
              ref.invalidate(equiposProvider);
              setState(() => _selected.clear());
            },
          ),
        ],
      ),
      body: Column(
        children: [
          _BulkBar(
            selected: _selected,
            grupos: grupos,
            targetId: _targetGrupoId,
            busy: _busy,
            onTargetChanged: (v) => setState(() => _targetGrupoId = v),
            onClear: () => setState(() => _selected.clear()),
            onApply: _applyBulk,
            onQuitar: _quitarBulk,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Buscar por nombre, IP, empleado o tag…',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                const SizedBox(width: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'sin', label: Text('Sin asignar')),
                    ButtonSegment(value: 'con', label: Text('Asignados')),
                    ButtonSegment(value: 'todos', label: Text('Todos')),
                  ],
                  selected: {_filtroGrupo},
                  onSelectionChanged: (s) =>
                      setState(() => _filtroGrupo = s.first),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: async.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
              data: (eqs) {
                final filtered = eqs.where((e) {
                  if (!_esComputadora(e.category)) return false;
                  if (_filtroGrupo == 'sin' && e.grupoId != null) return false;
                  if (_filtroGrupo == 'con' && e.grupoId == null) return false;
                  final q = _query.trim().toLowerCase();
                  if (q.isEmpty) return true;
                  return e.name.toLowerCase().contains(q) ||
                      (e.ip?.toLowerCase().contains(q) ?? false) ||
                      (e.employeeName?.toLowerCase().contains(q) ?? false) ||
                      e.ref.toLowerCase().contains(q);
                }).toList(growable: false);

                if (filtered.isEmpty) {
                  final msg = _filtroGrupo == 'sin'
                      ? 'Todos los equipos ya están asignados a un grupo. '
                          'Cambia el filtro a "Asignados" o "Todos" para revisarlos.'
                      : 'No hay equipos que coincidan con el filtro.';
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(msg, textAlign: TextAlign.center),
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async => ref.invalidate(equiposProvider),
                  child: ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final e = filtered[i];
                      return _EquipoRow(
                        equipo: e,
                        selected: _selected.contains(e.ref),
                        busy: _busy,
                        grupos: grupos,
                        onSelect: (v) => setState(() {
                          if (v == true) {
                            _selected.add(e.ref);
                          } else {
                            _selected.remove(e.ref);
                          }
                        }),
                        onCambiarGrupo: (gid) => _cambiarGrupo(e, gid),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _cambiarGrupo(Equipo e, int? gid) async {
    setState(() => _busy = true);
    try {
      if (gid == null) {
        await ref.read(proxyApiProvider).quitarEquipoDeGrupo(e.ref);
      } else {
        await ref.read(proxyApiProvider).asignarEquipo(e.ref, gid);
      }
      ref.invalidate(equiposProvider);
      ref.invalidate(gruposProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(gid == null
              ? 'Equipo ${e.ref} quitado del grupo'
              : 'Equipo ${e.ref} movido al grupo'),
        ));
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Error: $err'),
          backgroundColor: Colors.red.shade700,
        ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _applyBulk() async {
    if (_selected.isEmpty || _targetGrupoId == null) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(proxyApiProvider)
          .asignarEquipoLote(_selected.toList(), _targetGrupoId!);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${_selected.length} equipos asignados al grupo #$_targetGrupoId'),
      ));
      setState(() => _selected.clear());
      ref.invalidate(equiposProvider);
      ref.invalidate(gruposProvider);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Error: $e'),
        backgroundColor: Colors.red.shade700,
      ));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _quitarBulk() async {
    if (_selected.isEmpty) return;
    setState(() => _busy = true);
    var ok = 0;
    var fail = 0;
    for (final refName in _selected.toList()) {
      try {
        await ref.read(proxyApiProvider).quitarEquipoDeGrupo(refName);
        ok++;
      } catch (_) {
        fail++;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (fail == 0) _selected.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Quitados del grupo: $ok · Fallidos: $fail'),
      backgroundColor: fail == 0 ? null : Colors.orange.shade700,
    ));
    ref.invalidate(equiposProvider);
    ref.invalidate(gruposProvider);
  }
}

// ─────────────────────────── Fila ───────────────────────────

class _EquipoRow extends StatelessWidget {
  final Equipo equipo;
  final bool selected;
  final bool busy;
  final List<Grupo> grupos;
  final ValueChanged<bool?> onSelect;
  final ValueChanged<int?> onCambiarGrupo;

  const _EquipoRow({
    required this.equipo,
    required this.selected,
    required this.busy,
    required this.grupos,
    required this.onSelect,
    required this.onCambiarGrupo,
  });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final grupoNombre = equipo.grupoId == null
        ? null
        : grupos
            .where((g) => g.id == equipo.grupoId)
            .map((g) => g.name)
            .firstOrNull;
    final subtitle = <String>[
      equipo.ref,
      if (equipo.ip != null && equipo.ip!.isNotEmpty) equipo.ip!,
      if (equipo.employeeName != null && equipo.employeeName!.isNotEmpty)
        '👤 ${equipo.employeeName}',
    ].join(' · ');

    return ListTile(
      leading: Checkbox(value: selected, onChanged: busy ? null : onSelect),
      title: Text(equipo.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitle, style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 4),
          if (grupoNombre == null)
            Text(
              'Sin grupo asignado',
              style: TextStyle(
                fontSize: 11,
                color: c.error,
                fontWeight: FontWeight.w600,
              ),
            )
          else
            Text(
              'En grupo: $grupoNombre',
              style: TextStyle(
                fontSize: 11,
                color: c.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
      trailing: DropdownButton<int?>(
        value: equipo.grupoId,
        hint: const Text('Sin grupo'),
        underline: const SizedBox.shrink(),
        isDense: true,
        items: [
          const DropdownMenuItem(value: null, child: Text('Sin grupo')),
          ...grupos
              .map((g) => DropdownMenuItem(value: g.id, child: Text(g.name))),
        ],
        onChanged: busy ? null : onCambiarGrupo,
      ),
    );
  }
}

// ─────────────────────────── Barra de acciones ───────────────────────────

class _BulkBar extends StatelessWidget {
  final Set<String> selected;
  final List<Grupo> grupos;
  final int? targetId;
  final bool busy;
  final ValueChanged<int?> onTargetChanged;
  final VoidCallback onClear;
  final VoidCallback onApply;
  final VoidCallback onQuitar;

  const _BulkBar({
    required this.selected,
    required this.grupos,
    required this.targetId,
    required this.busy,
    required this.onTargetChanged,
    required this.onClear,
    required this.onApply,
    required this.onQuitar,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Chip(label: Text('${selected.length} seleccionados')),
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButtonFormField<int>(
              value: targetId,
              decoration: const InputDecoration(
                labelText: 'Asignar al grupo',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: grupos
                  .map((g) =>
                      DropdownMenuItem(value: g.id, child: Text(g.name)))
                  .toList(),
              onChanged: busy ? null : onTargetChanged,
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: busy || selected.isEmpty ? null : onQuitar,
            child: const Text('Quitar del grupo'),
          ),
          TextButton(
            onPressed: busy ? null : onClear,
            child: const Text('Limpiar'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed:
                busy || selected.isEmpty || targetId == null ? null : onApply,
            icon: busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            label: Text(busy ? 'Aplicando…' : 'Asignar'),
          ),
        ],
      ),
    );
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
