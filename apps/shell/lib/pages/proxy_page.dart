import 'package:flutter/material.dart';

import 'equipos_page.dart';
import 'grupos_page.dart';
import 'sitios_page.dart';

class ProxyPage extends StatelessWidget {
  const ProxyPage({super.key});

  @override
  Widget build(BuildContext context) => const DefaultTabController(
        length: 3,
        child: Column(children: [
          TabBar(tabs: [Tab(text: 'Sitios'), Tab(text: 'Grupos'), Tab(text: 'Equipos')]),
          Expanded(child: TabBarView(children: [SitiosPage(), GruposPage(), EquiposPage()])),
        ]),
      );
}