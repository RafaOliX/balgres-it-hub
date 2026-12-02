import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../proxy/providers.dart';
import 'equipos_page.dart';
import 'grupos_page.dart';
import 'sitios_page.dart';

class ProxyPage extends ConsumerStatefulWidget {
  const ProxyPage({super.key});
  @override
  ConsumerState<ProxyPage> createState() => _ProxyPageState();
}

class _ProxyPageState extends ConsumerState<ProxyPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tc;

  @override
  void initState() {
    super.initState();
    _tc = TabController(
      length: 3,
      vsync: this,
      initialIndex: ref.read(selectedProxyTabProvider),
    );
    _tc.addListener(() {
      if (_tc.indexIsChanging) return;
      ref.read(selectedProxyTabProvider.notifier).state = _tc.index;
    });
    ref.listenManual(selectedProxyTabProvider, (prev, next) {
      if (_tc.index != next) _tc.animateTo(next);
    });
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Volver a Herramientas',
          onPressed: () => context.go('/herramientas'),
        ),
        title: const Text('Proxy (Squid)'),
        bottom: TabBar(
          controller: _tc,
          tabs: const [
            Tab(icon: Icon(Icons.public), text: '1. Sitios'),
            Tab(icon: Icon(Icons.group_work), text: '2. Grupos'),
            Tab(icon: Icon(Icons.devices), text: '3. Equipos'),
          ],
        ),
      ),
      body: Column(
        children: [
          const _WorkflowStrip(),
          const _ResumenBar(),
          Expanded(
            child: TabBarView(
              controller: _tc,
              children: const [SitiosPage(), GruposPage(), EquiposPage()],
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkflowStrip extends StatelessWidget {
  const _WorkflowStrip();

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: c.surfaceContainerHighest.withValues(alpha: 0.4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: const [
          _Step(icon: Icons.public, num: '1', label: 'Crea listas de sitios'),
          Icon(Icons.arrow_forward, size: 16),
          _Step(
              icon: Icons.group_work,
              num: '2',
              label: 'Combínalas en grupos con una regla'),
          Icon(Icons.arrow_forward, size: 16),
          _Step(
              icon: Icons.devices,
              num: '3',
              label: 'Asigna equipos a cada grupo'),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final IconData icon;
  final String num;
  final String label;
  const _Step({required this.icon, required this.num, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 12,
          child: Text(num,
              style: const TextStyle(
                  fontSize: 12, fontWeight: FontWeight.bold)),
        ),
        const SizedBox(width: 6),
        Icon(icon, size: 16),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}

class _ResumenBar extends ConsumerWidget {
  const _ResumenBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listas = ref.watch(listasProvider).maybeWhen(
        data: (l) => l.length, orElse: () => null);
    final grupos = ref.watch(gruposProvider).maybeWhen(
        data: (g) => g.length, orElse: () => null);
    final equipos = ref.watch(equiposProvider).maybeWhen(
        data: (e) => e.where((x) => x.grupoId != null).length,
        orElse: () => null);
    final totalEquipos = ref.watch(equiposProvider).maybeWhen(
        data: (e) => e.length, orElse: () => null);

    Widget chip(IconData i, String label, Color color) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Chip(
            avatar: Icon(i, size: 16, color: color),
            label: Text(label, style: const TextStyle(fontSize: 12)),
            visualDensity: VisualDensity.compact,
          ),
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Wrap(
        children: [
          chip(Icons.public, listas == null ? '…' : '$listas listas',
              Colors.indigo),
          chip(Icons.group_work,
              grupos == null ? '…' : '$grupos grupos', Colors.teal),
          chip(
            Icons.devices,
            equipos == null || totalEquipos == null
                ? '…'
                : '$equipos/$totalEquipos equipos asignados',
            Colors.deepOrange,
          ),
        ],
      ),
    );
  }
}
