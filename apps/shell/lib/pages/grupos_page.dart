import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../proxy/api.dart';
import '../proxy/providers.dart';

// ─────────────────────────── Etiquetas de política ───────────────────────────

String policyTitle(String policy) => switch (policy) {
      'estandar' => 'Solo bloquear lo listado',
      'restringido' => 'Solo permitir lo listado',
      _ => policy,
    };

String policyDescription(String policy) => switch (policy) {
      'estandar' =>
        'Los equipos de este grupo pueden navegar a todo EXCEPTO a los dominios de sus listas. Es el modo habitual.',
      'restringido' =>
        'Los equipos de este grupo SOLO pueden navegar a los dominios de sus listas. Todo lo demás se bloquea.',
      _ => '',
    };

IconData policyIcon(String policy) => switch (policy) {
      'estandar' => Icons.block,
      'restringido' => Icons.lock,
      _ => Icons.shield,
    };

// ─────────────────────────── Página ───────────────────────────

class GruposPage extends ConsumerWidget {
  const GruposPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(gruposProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Grupos'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Recargar',
            onPressed: () => ref.invalidate(gruposProvider),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'Nuevo grupo',
            onPressed: () => _editarGrupoDialog(context, ref, null),
          ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (gs) {
          if (gs.isEmpty) {
            return _EmptyState(
              icon: Icons.group_work,
              title: 'Aún no tienes grupos',
              body:
                  'Un grupo combina una regla (bloquear o permitir) con una o más listas de sitios. '
                  'A cada grupo le asignas equipos, y todos los equipos del grupo heredan esas reglas.',
              actions: [
                FilledButton.icon(
                  icon: const Icon(Icons.add),
                  label: const Text('Crear primer grupo'),
                  onPressed: () => _editarGrupoDialog(context, ref, null),
                ),
              ],
            );
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(gruposProvider),
            child: ListView.builder(
              itemCount: gs.length,
              itemBuilder: (_, i) => _GrupoTile(grupo: gs[i]),
            ),
          );
        },
      ),
    );
  }
}

class _GrupoTile extends ConsumerWidget {
  final Grupo grupo;
  const _GrupoTile({required this.grupo});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final totalDominios = grupo.listas.fold<int>(
        0, (acc, l) => acc + _dominiosDeLista(ref, l.id));
    final c = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(policyIcon(grupo.policy), color: c.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(grupo.name,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        policyTitle(grupo.policy),
                        style: TextStyle(fontSize: 12, color: c.primary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  tooltip: 'Editar grupo',
                  onPressed: () => _editarGrupoDialog(context, ref, grupo),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline,
                      size: 20, color: Colors.red),
                  tooltip: 'Eliminar grupo',
                  onPressed: () => _borrarGrupo(context, ref),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _MiniLine(
              icon: Icons.shield_outlined,
              label: grupo.policy == 'restringido'
                  ? 'Solo permite navegar a $totalDominios dominios'
                  : 'Bloquea $totalDominios dominios',
            ),
            if (grupo.listas.isNotEmpty)
              _MiniLine(
                icon: Icons.list_alt,
                label:
                    'Listas: ${grupo.listas.map((l) => l.name).join(", ")}',
              )
            else
              const _MiniLine(
                icon: Icons.warning_amber_rounded,
                label: 'Sin listas asociadas (no aplica ninguna regla)',
                warn: true,
              ),
            if (grupo.equiposCount != null)
              _MiniLine(
                icon: Icons.devices,
                label: grupo.equiposCount == 0
                    ? 'Sin equipos asignados todavía'
                    : '${grupo.equiposCount} equipos asignados',
              ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.add_link, size: 18),
                label: const Text('Asignar equipos'),
                onPressed: () {
                  ref.read(pendingGroupFilterProvider.notifier).state =
                      grupo.id;
                  ref.read(selectedProxyTabProvider.notifier).state =
                      2; // Equipos
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  int _dominiosDeLista(WidgetRef ref, int id) {
    final listas = ref.watch(listasProvider).maybeWhen(
        data: (l) => l, orElse: () => const <Lista>[]);
    for (final l in listas) {
      if (l.id == id) return l.domains.length;
    }
    return 0;
  }

  Future<void> _borrarGrupo(BuildContext context, WidgetRef ref) async {
    final body = grupo.equiposCount != null && grupo.equiposCount! > 0
        ? '"${grupo.name}" tiene ${grupo.equiposCount} equipos asignados. '
            'Al eliminar el grupo, esos equipos quedarán SIN restricciones (solo sujetos a la política general de la red).'
        : '¿Eliminar el grupo "${grupo.name}"?';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar grupo'),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(proxyApiProvider).borrarGrupo(grupo.id);
      ref.invalidate(gruposProvider);
      ref.invalidate(equiposProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Grupo eliminado')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Error: $e'),
          backgroundColor: Colors.red.shade700,
        ));
      }
    }
  }
}

class _MiniLine extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool warn;
  const _MiniLine({required this.icon, required this.label, this.warn = false});

  @override
  Widget build(BuildContext context) {
    final color = warn
        ? Colors.orange.shade800
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(label,
                style: TextStyle(fontSize: 12.5, color: color)),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────── Diálogo crear/editar ───────────────────────────

Future<void> _editarGrupoDialog(
    BuildContext context, WidgetRef ref, Grupo? edit) async {
  final nameCtrl = TextEditingController(text: edit?.name ?? '');
  var policy = edit?.policy ?? 'estandar';
  final selectedListaIds = <int>{...?edit?.listas.map((l) => l.id)};
  final listasAsync = ref.read(listasProvider);
  final listas =
      listasAsync.maybeWhen(data: (l) => l, orElse: () => const <Lista>[]);

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(edit == null ? 'Nuevo grupo' : 'Editar grupo'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Nombre del grupo',
                    hintText: 'Ej: Empleados, Ventas, Almacén…',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('¿Cómo debe comportarse?',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                RadioListTile<String>(
                  value: 'estandar',
                  groupValue: policy,
                  onChanged: (v) => setLocal(() => policy = v!),
                  title: const Text('Solo bloquear lo listado'),
                  subtitle: Text(policyDescription('estandar'),
                      style: const TextStyle(fontSize: 12)),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
                RadioListTile<String>(
                  value: 'restringido',
                  groupValue: policy,
                  onChanged: (v) => setLocal(() => policy = v!),
                  title: const Text('Solo permitir lo listado'),
                  subtitle: Text(policyDescription('restringido'),
                      style: const TextStyle(fontSize: 12)),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
                const SizedBox(height: 16),
                const Text('Listas de sitios que aplican',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                if (listas.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text(
                      'No hay listas creadas. Ve a la pestaña "1. Sitios" para crear al menos una.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  )
                else
                  ...listas.map((l) => CheckboxListTile(
                        dense: true,
                        value: selectedListaIds.contains(l.id),
                        title: Text(l.name),
                        subtitle: Text('${l.domains.length} dominios'),
                        contentPadding: EdgeInsets.zero,
                        onChanged: (v) => setLocal(() {
                          if (v == true) {
                            selectedListaIds.add(l.id);
                          } else {
                            selectedListaIds.remove(l.id);
                          }
                        }),
                      )),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(edit == null ? 'Crear grupo' : 'Guardar')),
        ],
      ),
    ),
  );

  if (ok != true) return;
  if (nameCtrl.text.trim().isEmpty) return;
  final api = ref.read(proxyApiProvider);
  try {
    if (edit == null) {
      await api.crearGrupo(
        nameCtrl.text.trim(),
        policy,
        selectedListaIds.toList(),
      );
    } else {
      await api.editarGrupo(
        edit.id,
        nameCtrl.text.trim(),
        policy,
        selectedListaIds.toList(),
      );
    }
    ref.invalidate(gruposProvider);
    ref.invalidate(equiposProvider);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            edit == null ? 'Grupo creado' : 'Grupo actualizado'),
      ));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Error: $e'),
        backgroundColor: Colors.red.shade700,
      ));
    }
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final List<Widget> actions;
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.body,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 16),
              Text(title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(body,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 24),
              Wrap(spacing: 8, children: actions),
            ],
          ),
        ),
      ),
    );
  }
}
