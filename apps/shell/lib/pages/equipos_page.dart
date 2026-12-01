import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../proxy/api.dart';
import '../proxy/providers.dart';

class EquiposPage extends ConsumerStatefulWidget {
  const EquiposPage({super.key});
  @override
  ConsumerState<EquiposPage> createState() => _EquiposPageState();
}

class _EquiposPageState extends ConsumerState<EquiposPage> {
  final _selected = <String>{};
  int? _targetGrupoId;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(equiposProvider);
    final gruposAsync = ref.watch(gruposProvider);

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
            gruposAsync: gruposAsync,
            targetId: _targetGrupoId,
            busy: _busy,
            onTargetChanged: (v) => setState(() => _targetGrupoId = v),
            onClear: () => setState(() => _selected.clear()),
            onApply: _applyBulk,
          ),
          const Divider(height: 1),
          Expanded(
            child: async.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
              data: (eqs) {
                if (eqs.isEmpty) {
                  return const Center(child: Text('No hay equipos'));
                }
                return RefreshIndicator(
                  onRefresh: () async => ref.invalidate(equiposProvider),
                  child: ListView.builder(
                    itemCount: eqs.length,
                    itemBuilder: (_, i) {
                      final e = eqs[i];
                      final subtitleParts = <String>[
                        if (e.ip != null && e.ip!.isNotEmpty) e.ip!,
                        if (e.employeeName != null && e.employeeName!.isNotEmpty)
                          e.employeeName!,
                      ];
                      return CheckboxListTile(
                        value: _selected.contains(e.ref),
                        onChanged: _busy
                            ? null
                            : (v) => setState(() {
                                  if (v == true) {
                                    _selected.add(e.ref);
                                  } else {
                                    _selected.remove(e.ref);
                                  }
                                }),
                        title: Text(e.name),
                        subtitle: subtitleParts.isEmpty
                            ? Text(e.ref, style: const TextStyle(fontSize: 12))
                            : Text('${e.ref} · ${subtitleParts.join(" · ")}'),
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

  Future<void> _applyBulk() async {
    if (_selected.isEmpty || _targetGrupoId == null) return;
    setState(() => _busy = true);
    final api = ref.read(proxyApiProvider);
    try {
      await api.asignarEquipoLote(_selected.toList(), _targetGrupoId!);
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
}

class _BulkBar extends StatelessWidget {
  final Set<String> selected;
  final AsyncValue<List<Grupo>> gruposAsync;
  final int? targetId;
  final bool busy;
  final ValueChanged<int?> onTargetChanged;
  final VoidCallback onClear;
  final VoidCallback onApply;

  const _BulkBar({
    required this.selected,
    required this.gruposAsync,
    required this.targetId,
    required this.busy,
    required this.onTargetChanged,
    required this.onClear,
    required this.onApply,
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
            child: gruposAsync.maybeWhen(
              data: (gs) => DropdownButtonFormField<int>(
                value: targetId,
                decoration: const InputDecoration(
                  labelText: 'Grupo destino',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: gs
                    .map((g) =>
                        DropdownMenuItem(value: g.id, child: Text(g.name)))
                    .toList(),
                onChanged: busy ? null : onTargetChanged,
              ),
              orElse: () => const SizedBox.shrink(),
            ),
          ),
          const SizedBox(width: 8),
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
