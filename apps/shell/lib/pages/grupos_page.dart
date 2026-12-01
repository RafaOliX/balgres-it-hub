import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../proxy/api.dart';
import '../proxy/providers.dart';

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
            onPressed: () => _nuevoGrupo(context, ref),
          ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (gs) {
          if (gs.isEmpty) {
            return const Center(child: Text('No hay grupos configurados'));
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(gruposProvider),
            child: ListView.builder(
              itemCount: gs.length,
              itemBuilder: (_, i) {
                final g = gs[i];
                final listasTxt = g.listas.isEmpty
                    ? 'Sin listas'
                    : 'Listas: ${g.listas.map((l) => l.name).join(", ")}';
                return Card(
                  margin:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: ListTile(
                    leading: const Icon(Icons.group_work),
                    title: Text(g.name),
                    subtitle: Text('Política: ${g.policy} · $listasTxt'),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Future<void> _nuevoGrupo(BuildContext context, WidgetRef ref) async {
    final nameCtrl = TextEditingController();
    var policy = 'estandar';
    final selectedListaIds = <int>{};
    final listasAsync = ref.read(listasProvider);
    final listas =
        listasAsync.maybeWhen(data: (l) => l, orElse: () => const <Lista>[]);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Nuevo grupo'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Nombre',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: policy,
                    decoration: const InputDecoration(
                      labelText: 'Política',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'estandar', child: Text('Estándar')),
                      DropdownMenuItem(
                          value: 'restringido', child: Text('Restringido')),
                    ],
                    onChanged: (v) =>
                        setLocal(() => policy = v ?? 'estandar'),
                  ),
                  const SizedBox(height: 12),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Listas a las que aplica',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  if (listas.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('No hay listas creadas todavía',
                          style: TextStyle(color: Colors.grey)),
                    )
                  else
                    ...listas.map((l) => CheckboxListTile(
                          dense: true,
                          value: selectedListaIds.contains(l.id),
                          title: Text(l.name),
                          subtitle: Text('${l.domains.length} dominios'),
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
                child: const Text('Crear')),
          ],
        ),
      ),
    );

    if (ok != true) return;
    if (nameCtrl.text.trim().isEmpty) return;
    try {
      await ref.read(proxyApiProvider).crearGrupo(
            nameCtrl.text.trim(),
            policy,
            selectedListaIds.toList(),
          );
      ref.invalidate(gruposProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Grupo creado')),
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
