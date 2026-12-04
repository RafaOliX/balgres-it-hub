import 'package:balgres_it_inventario/balgres_it_inventario.dart' show apiError;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../proxy/api.dart';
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

String _two(int n) => n.toString().padLeft(2, '0');
String _hora(DateTime d) => '${_two(d.day)}/${_two(d.month)} ${_two(d.hour)}:${_two(d.minute)}';

List<Map<String, dynamic>> _lst(Object? v) =>
    [for (final e in (v as List? ?? const [])) Map<String, dynamic>.from(e as Map)];

String _quien(Map<String, dynamic> m) =>
    [m['tag'], if ((m['responsable'] ?? '').toString().isNotEmpty) '👤 ${m['responsable']}']
        .whereType<String>()
        .join(' · ');

class LogsPage extends ConsumerStatefulWidget {
  const LogsPage({super.key});
  @override
  ConsumerState<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends ConsumerState<LogsPage> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _refrescar() {
    ref.invalidate(logsResumenProvider);
    ref.invalidate(bloqueosProvider);
  }

  @override
  Widget build(BuildContext context) {
    final horas = ref.watch(logsHorasProvider);
    final resumen = ref.watch(logsResumenProvider);
    final bloqueos = ref.watch(bloqueosProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Logs y bloqueos'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), tooltip: 'Recargar', onPressed: _refrescar),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => _refrescar(),
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const _MotivoChips(),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 24, label: Text('24 h')),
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
                      hintText: 'Filtrar por IP o dominio…',
                      border: const OutlineInputBorder(),
                      suffixIcon: _q.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _q.clear();
                                ref.read(logsFiltroProvider.notifier).state = '';
                                setState(() {});
                              },
                            ),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (v) => ref.read(logsFiltroProvider.notifier).state = v,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            resumen.when(
              loading: () => const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
              error: (e, _) => Text('Error: ${apiError(e)}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
              data: (d) => _Resumen(d: d),
            ),
            const SizedBox(height: 16),
            Text('Bloqueos recientes', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            bloqueos.when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text('Error: ${apiError(e)}'),
              data: (l) => l.isEmpty
                  ? const Padding(padding: EdgeInsets.all(16), child: Text('Sin bloqueos en este periodo.'))
                  : Card(
                      child: Column(children: [
                        for (final b in l)
                          ListTile(
                            dense: true,
                            leading: Icon(b.motivo == 'hub' ? Icons.block : Icons.help_outline, size: 20,
                                color: b.motivo == 'hub' ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.onSurfaceVariant),
                            title: Text(b.domain, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text([
                              _hora(b.at),
                              b.ip,
                              if (b.motivo != 'hub') 'regla ajena al hub',
              if (b.tag != null) b.tag!,
                              if ((b.responsable ?? '').isNotEmpty) '👤 ${b.responsable}',
                            ].join(' · ')),
                            trailing: b.hits > 1 ? Chip(label: Text('×${b.hits}'), visualDensity: VisualDensity.compact) : null,
                          ),
                      ]),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Resumen extends StatelessWidget {
  final Map<String, dynamic> d;
  const _Resumen({required this.d});

  @override
  Widget build(BuildContext context) {
    final cons = Map<String, dynamic>.from(d['consumo'] as Map? ?? {});
    final doms = _lst(d['top_dominios']);
    final ipsBloq = _lst(d['top_ips_bloqueadas']);
    final uso = _lst(cons['por_ip']);
    final dias = _lst(cons['por_dia']);
    final ultima = d['ultima_actividad'] as String?;
    final vacio = doms.isEmpty && uso.isEmpty;

    final kpis = Wrap(spacing: 10, runSpacing: 10, children: [
      _Kpi('Bloqueos', '${d['bloqueos_total'] ?? 0}', Icons.block),
      _Kpi('Consumo', _fmtBytes((cons['bytes_total'] as num?) ?? 0), Icons.data_usage),
      _Kpi('Peticiones', '${cons['requests_total'] ?? 0}', Icons.swap_vert),
      _Kpi('Último bloqueo', ultima == null ? '—' : _hora(DateTime.parse(ultima).toLocal()), Icons.schedule),
    ]);

    if (vacio) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        kpis,
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Aún no llegan logs del Squid. Revisa que proxy-hub-sync corra en el servidor '
              'y que pueda leer el access.log (variable SQUID_ACCESS_LOG).'),
        ),
      ]);
    }

    final maxDom = doms.fold<int>(1, (m, e) => (e['hits'] as int) > m ? e['hits'] as int : m);
    final maxIpB = ipsBloq.fold<int>(1, (m, e) => (e['hits'] as int) > m ? e['hits'] as int : m);
    final maxUso = uso.fold<int>(1, (m, e) => (e['bytes'] as int) > m ? e['bytes'] as int : m);
    final maxDia = dias.fold<int>(1, (m, e) => (e['bytes'] as int) > m ? e['bytes'] as int : m);

    final izq = [
      _Panel('Dominios más bloqueados', [
        for (final e in doms) _Bar(e['domain'] as String, null, e['hits'] as int, maxDom, '${e['hits']}'),
      ]),
      _Panel('IPs con más bloqueos', [
        for (final e in ipsBloq) _Bar(e['ip'] as String, _quien(e), e['hits'] as int, maxIpB, '${e['hits']}'),
      ]),
    ];
    final der = [
      _Panel('Consumo por equipo (desde ${cons['desde']})', [
        for (final e in uso) _Bar(e['ip'] as String, _quien(e), e['bytes'] as int, maxUso, _fmtBytes(e['bytes'] as num)),
      ]),
      _Panel('Consumo por día', [
        for (final e in dias) _Bar(e['day'] as String, null, e['bytes'] as int, maxDia, _fmtBytes(e['bytes'] as num)),
      ]),
    ];

    return LayoutBuilder(builder: (context, cs) {
      final wide = cs.maxWidth >= 900;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        kpis,
        const SizedBox(height: 12),
        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(children: izq)),
            const SizedBox(width: 12),
            Expanded(child: Column(children: der)),
          ])
        else ...[...izq, ...der],
      ]);
    });
  }
}

class _Kpi extends StatelessWidget {
  final String label, value;
  final IconData icon;
  const _Kpi(this.label, this.value, this.icon);

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return SizedBox(
      width: 190,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Icon(icon, color: c.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                Text(label, style: TextStyle(fontSize: 12, color: c.onSurfaceVariant)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Panel(this.title, this.children);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (children.isEmpty) Text('Sin datos', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ...children,
          ]),
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  final String label;
  final String? sub;
  final int value, max;
  final String trailing;
  const _Bar(this.label, this.sub, this.value, this.max, this.trailing);

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        SizedBox(
          width: 190,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
            if ((sub ?? '').isNotEmpty)
              Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: c.onSurfaceVariant)),
          ]),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: max == 0 ? 0 : value / max, minHeight: 10),
          ),
        ),
        SizedBox(width: 76, child: Text(trailing, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
      ]),
    );
  }
}

/// Qué bloqueos listar: los que explica el hub, los ajenos (deny all, reglas propias del squid.conf) o todos.
class _MotivoChips extends ConsumerWidget {
  const _MotivoChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SegmentedButton<String>(
      segments: const [
        ButtonSegment(value: 'hub', label: Text('Del hub')),
        ButtonSegment(value: 'ajeno', label: Text('Ajenos')),
        ButtonSegment(value: 'todos', label: Text('Todos')),
      ],
      selected: {ref.watch(logsMotivoProvider)},
      onSelectionChanged: (s) => ref.read(logsMotivoProvider.notifier).state = s.first,
    );
  }
}
