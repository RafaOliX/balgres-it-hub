import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../proxy/api.dart';
import '../proxy/providers.dart';

class _Plantilla {
  final String name;
  final IconData icon;
  final List<String> domains;
  const _Plantilla(this.name, this.icon, this.domains);
}

const _plantillas = <_Plantilla>[
  _Plantilla('Redes sociales', Icons.share, [
    'facebook.com', 'instagram.com', 'tiktok.com', 'twitter.com', 'x.com',
    'snapchat.com', 'threads.net', 'reddit.com', 'pinterest.com',
  ]),
  _Plantilla('Streaming / vídeo', Icons.play_circle, [
    'youtube.com', 'netflix.com', 'twitch.tv', 'hulu.com', 'disneyplus.com',
    'primevideo.com', 'hbomax.com', 'max.com',
  ]),
  _Plantilla('Juegos', Icons.sports_esports, [
    'steamcommunity.com', 'epicgames.com', 'roblox.com', 'minecraft.net',
    'riotgames.com', 'ea.com', 'battle.net',
  ]),
  _Plantilla('Mensajería', Icons.chat_bubble, [
    'whatsapp.com', 'telegram.org', 'signal.org', 'discord.com',
  ]),
  _Plantilla('Compras', Icons.shopping_cart, [
    'amazon.com', 'mercadolibre.com', 'ebay.com', 'aliexpress.com',
    'shein.com', 'temu.com',
  ]),
];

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
            return _EmptyState(
              icon: Icons.public,
              title: 'Aún no tienes listas de sitios',
              body:
                  'Una lista es un conjunto de dominios que luego asociarás a un grupo. '
                  'Empieza con una plantilla (Redes sociales, Streaming, etc.) o crea una vacía.',
              actions: [
                FilledButton.icon(
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('Crear desde plantilla'),
                  onPressed: () => _nuevaLista(context, ref, fromTemplate: true),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add),
                  label: const Text('Lista vacía'),
                  onPressed: () => _nuevaLista(context, ref),
                ),
              ],
            );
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
}

class _ListaTile extends ConsumerWidget {
  final Lista lista;
  const _ListaTile({required this.lista});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final grupos = ref.watch(gruposProvider).maybeWhen(
        data: (g) => g.where((x) => x.listas.any((l) => l.id == lista.id)).toList(),
        orElse: () => const <Grupo>[]);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ExpansionTile(
        leading: const Icon(Icons.public),
        title: Text(lista.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${lista.domains.length} dominios'),
            if (grupos.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Usada por: ${grupos.map((g) => g.name).join(", ")}',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 20),
              tooltip: 'Editar nombre',
              onPressed: () => _editarLista(context, ref),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline,
                  size: 20, color: Colors.red),
              tooltip: 'Eliminar lista',
              onPressed: () => _borrarLista(context, ref, grupos.isNotEmpty),
            ),
            const Icon(Icons.expand_more),
          ],
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (lista.domains.isEmpty)
                  const Text('Sin dominios',
                      style: TextStyle(color: Colors.grey))
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: lista.domains
                        .map((d) => Chip(
                              label: Text(d),
                              onDeleted: () => _borrarDominio(context, ref, d),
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

  Future<void> _editarLista(BuildContext context, WidgetRef ref) async {
    final name = await _promptText(context, 'Editar lista', 'Nombre',
        initial: lista.name);
    if (name == null || name.trim().isEmpty || name.trim() == lista.name) {
      return;
    }
    try {
      await ref.read(proxyApiProvider).editarLista(lista.id, name.trim());
      ref.invalidate(listasProvider);
      ref.invalidate(gruposProvider);
      if (context.mounted) _snack(context, 'Lista actualizada');
    } catch (e) {
      if (context.mounted) _snack(context, 'Error: $e', error: true);
    }
  }

  Future<void> _borrarLista(
      BuildContext context, WidgetRef ref, bool enUso) async {
    final body = enUso
        ? 'La lista "${lista.name}" está asociada a uno o más grupos. '
            'Al borrarla, esos grupos perderán sus dominios y dejarán de bloquearlos.'
        : '¿Eliminar la lista "${lista.name}"?';
    final ok = await _confirm(context, 'Eliminar lista', body);
    if (ok != true) return;
    try {
      await ref.read(proxyApiProvider).borrarLista(lista.id);
      ref.invalidate(listasProvider);
      ref.invalidate(gruposProvider);
      if (context.mounted) _snack(context, 'Lista eliminada');
    } catch (e) {
      if (context.mounted) _snack(context, 'Error: $e', error: true);
    }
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
      await ref.read(proxyApiProvider).removeDominio(lista.id, d);
      ref.invalidate(listasProvider);
    } catch (e) {
      if (context.mounted) _snack(context, 'Error: $e', error: true);
    }
  }
}

Future<void> _nuevaLista(BuildContext context, WidgetRef ref,
    {bool fromTemplate = false}) async {
  final nameCtrl = TextEditingController();
  _Plantilla? tpl;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('Nueva lista'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Nombre',
                  hintText: 'Ej: Redes sociales, Streaming…',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<_Plantilla>(
                value: tpl,
                decoration: const InputDecoration(
                  labelText: 'Plantilla (opcional)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Vacía')),
                  ..._plantillas.map((p) => DropdownMenuItem(
                        value: p,
                        child: Row(
                          children: [
                            Icon(p.icon, size: 18),
                            const SizedBox(width: 8),
                            Text('${p.name} (${p.domains.length})'),
                          ],
                        ),
                      )),
                ],
                onChanged: (v) => setLocal(() {
                  tpl = v;
                  if (v != null && nameCtrl.text.trim().isEmpty) {
                    nameCtrl.text = v.name;
                  }
                }),
              ),
            ],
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
    final api = ref.read(proxyApiProvider);
    final nueva = await api.crearLista(nameCtrl.text.trim());
    if (tpl != null && tpl!.domains.isNotEmpty) {
      await api.addDominios(nueva.id, tpl!.domains);
    }
    ref.invalidate(listasProvider);
    ref.invalidate(gruposProvider);
    if (context.mounted) {
      _snack(context, tpl == null
          ? 'Lista creada'
          : 'Lista creada con ${tpl!.domains.length} dominios de "${tpl!.name}"');
    }
  } catch (e) {
    if (context.mounted) _snack(context, 'Error: $e', error: true);
  }
}

// ─────────────────────────── helpers ───────────────────────────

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

Future<String?> _promptText(
  BuildContext context,
  String title,
  String label, {
  bool multiline = false,
  String initial = '',
}) {
  final ctrl = TextEditingController(text: initial);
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

Future<bool?> _confirm(BuildContext context, String title, String body) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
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
}

void _snack(BuildContext context, String msg, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(msg),
    backgroundColor: error ? Colors.red.shade700 : null,
  ));
}
