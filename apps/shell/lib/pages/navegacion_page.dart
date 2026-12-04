import 'package:balgres_it_inventario/balgres_it_inventario.dart' show apiError;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../proxy/providers.dart';

String _fmtBytes(num b) {
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${u[i]}';
}

/// Qué navegan los equipos del proxy: quién navega (izquierda) y qué sitios visita (derecha).
class NavegacionPage extends ConsumerStatefulWidget {
  const NavegacionPage({super.key});
  @override
  ConsumerState<NavegacionPage> createState() => _NavegacionPageState();
}

class _NavegacionPageState extends ConsumerState<NavegacionPage> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _refrescar() {
    ref.invalidate(visitasEquiposProvider);
    ref.invalidate(visitasProvider);
  }

  @override
  Widget build(BuildContext context) {
    final horas = ref.watch(logsHorasProvider);
    final ip = ref.watch(navIpProvider);
    final c = Theme.of(context).colorScheme;

    final equipos = ref.watch(visitasEquiposProvider).when(
          loading: () => const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => Text('Error: ${apiError(e)}', style: TextStyle(color: c.error)),
          data: (l) => l.isEmpty
              ? const Padding(padding: EdgeInsets.all(16), child: Text('Aún no hay navegación registrada. Revisa que proxy-hub-sync corra en el Squid.'))
              : Column(children: [
                  for (final e in l)
                    ListTile(
                      dense: true,
                      selected: e.ip == ip,
                      leading: const Icon(Icons.computer, size: 20),
                      title: Text(e.tag ?? e.ip, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text([
                        e.ip,
                        if ((e.responsable ?? '').isNotEmpty) '👤 ${e.responsable}',
                        '${e.dominios} sitios',
                      ].join(' · ')),
                      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text('${e.hits} pet.', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                        Text(_fmtBytes(e.bytes), style: TextStyle(fontSize: 11, color: c.onSurfaceVariant)),
                      ]),
                      onTap: () => ref.read(navIpProvider.notifier).state = e.ip == ip ? null : e.ip,
                    ),
                ]),
        );

    final sitios = ref.watch(visitasProvider).when(
          loading: () => const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          error: (e, _) => Text('Error: ${apiError(e)}', style: TextStyle(color: c.error)),
          data: (l) {
            if (l.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('Sin sitios para este filtro.'));
            final max = l.fold<int>(1, (m, v) => v.hits > m ? v.hits : m);
            return Column(children: [
              for (final v in l)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    SizedBox(
                      width: 210,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(v.domain, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                        Text('${v.ips} equipo${v.ips == 1 ? '' : 's'} · ${_fmtBytes(v.bytes)}', style: TextStyle(fontSize: 11, color: c.onSurfaceVariant)),
                      ]),
                    ),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(value: v.hits / max, minHeight: 10),
                      ),
                    ),
                    SizedBox(width: 56, child: Text('${v.hits}', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                  ]),
                ),
            ]);
          },
        );

    Widget panel(String title, Widget child) => SizedBox(
          width: double.infinity,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                child,
              ]),
            ),
          ),
        );

    final izq = panel('Quién navega · toca un equipo para ver sus sitios', equipos);
    final der = panel(ip == null ? 'Sitios más visitados' : 'Sitios visitados por $ip', sitios);

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async => _refrescar(),
        child: ListView(padding: const EdgeInsets.all(12), children: [
          Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 24, label: Text('Hoy')),
                ButtonSegment(value: 168, label: Text('7 días')),
                ButtonSegment(value: 720, label: Text('30 días')),
              ],
              selected: {horas},
              onSelectionChanged: (s) => ref.read(logsHorasProvider.notifier).state = s.first,
            ),
            SizedBox(
              width: 320,
              child: TextField(
                controller: _q,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'IP o sitio (ej. youtube)…',
                  border: const OutlineInputBorder(),
                  suffixIcon: _q.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _q.clear();
                            ref.read(navFiltroProvider.notifier).state = '';
                            setState(() {});
                          },
                        ),
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (v) => ref.read(navFiltroProvider.notifier).state = v,
              ),
            ),
            if (ip != null)
              InputChip(
                avatar: const Icon(Icons.computer, size: 16),
                label: Text('Equipo $ip'),
                onDeleted: () => ref.read(navIpProvider.notifier).state = null,
              ),
            IconButton(icon: const Icon(Icons.refresh), tooltip: 'Recargar', onPressed: _refrescar),
          ]),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, cs) {
            if (cs.maxWidth >= 900) {
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: izq),
                const SizedBox(width: 12),
                Expanded(child: der),
              ]);
            }
            return Column(children: [izq, der]);
          }),
          const SizedBox(height: 8),
          Text('Solo se ve el dominio: sin ssl_bump, HTTPS no revela la URL completa.',
              style: TextStyle(fontSize: 11, color: c.onSurfaceVariant)),
        ]),
      ),
    );
  }
}
