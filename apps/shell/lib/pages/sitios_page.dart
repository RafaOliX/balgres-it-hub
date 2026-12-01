import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../proxy/api.dart';
import '../proxy/providers.dart';

class SitiosPage extends ConsumerWidget {
  const SitiosPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(listasProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sitios'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Recargar',
            onPressed: () => ref.invalidate(listasProvider),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'Nueva lista',
            onPressed: () => _nuevaLista(context, ref),
          ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (listas) {
          if (listas.isEmpty) {
            return const Center(child: Text('No hay listas configuradas'));
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(listasProvider),
            child: ListView.builder(
              itemCount: listas.length,
              itemBuilder: (_, i) => _ListaTile(lista: listas[i]),
            ),
          );
        },
      ),
    );
  }

  Future<void> _nuevaLista(BuildContext context, WidgetRef ref) async {
    final name = await _promptText(context, 'Nueva lista', 'Nombre');
    if (name == null || name.trim().isEmpty) return;
    try {
      await ref.read(proxyApiProvider).crearLista(name.trim());
      ref.invalidate(listasProvider);
      if (context.mounted) _snack(context, 'Lista creada');
    } catch (e) {
      if (context.mounted) _snack(context, 'Error: $e', error: true);
    }
  }
}

class _ListaTile extends ConsumerWidget {
  final Lista lista;
  const _ListaTile({required this.lista});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ExpansionTile(
        leading: const Icon(Icons.public),
        title: Text(lista.name),
        subtitle: Text(
            '${lista.domains.length} dominios · ${lista.grupos.length} grupos'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (lista.domains.isEmpty)
                  const Text('Sin dominios', style: TextStyle(color: Colors.grey))
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: lista.domains
                        .map((d) => Chip(
                              label: Text(d),
                              onDeleted: () =>
                                  _borrarDominio(context, ref, d),
                            ))
                        .toList(),
                  ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    icon: const Icon(Icons.add),
                    label: const Text('Añadir dominios'),
                    onPressed: () => _addDominios(context, ref),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _addDominios(BuildContext context, WidgetRef ref) async {
    final raw = await _promptText(
      context,
      'Añadir dominios',
      'Separados por coma o salto de línea',
      multiline: true,
    );
    if (raw == null) return;
    final domains = raw
        .split(RegExp(r'[\s,]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (domains.isEmpty) return;
    try {
      await ref.read(proxyApiProvider).addDominios(lista.id, domains);
      ref.invalidate(listasProvider);
      if (context.mounted) {
        _snack(context, '${domains.length} dominios añadidos');
      }
    } catch (e) {
      if (context.mounted) _snack(context, 'Error: $e', error: true);
    }
  }

  Future<void> _borrarDominio(
      BuildContext context, WidgetRef ref, String d) async {
    try {
      await ref.read(proxyApiProvider).removeDominios(lista.id, [d]);
      ref.invalidate(listasProvider);
    } catch (e) {
      if (context.mounted) _snack(context, 'Error: $e', error: true);
    }
  }
}

Future<String?> _promptText(
  BuildContext context,
  String title,
  String label, {
  bool multiline = false,
}) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        maxLines: multiline ? 6 : 1,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Guardar')),
      ],
    ),
  );
}

void _snack(BuildContext context, String msg, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(msg),
    backgroundColor: error ? Colors.red.shade700 : null,
  ));
}
