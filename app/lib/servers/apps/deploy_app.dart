// Servers module — Deploy app: three workflows in one window.
//   • Backend      — container git (fetch/pull/cherry-pick) + pm2 reload/logs.
//   • Frontend build — run the server's own deploy*.sh scripts, streamed.
//   • Frontend zip   — upload a local build zip and roll it into dist-serve.
// Each tab streams output live so long builds never feel frozen.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../ssh/ssh_connection.dart';
import 'deploy/backend_tab.dart';
import 'deploy/frontend_build_tab.dart';
import 'deploy/frontend_zip_tab.dart';

class DeployApp extends StatelessWidget {
  const DeployApp({super.key, required this.connection, this.loginAs});
  final ServerConnection connection;
  final String? loginAs;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          Container(
            decoration: const BoxDecoration(
              color: T.surface,
              border: Border(bottom: BorderSide(color: Colors.white10)),
            ),
            child: const TabBar(
              isScrollable: true,
              labelColor: T.ink,
              unselectedLabelColor: T.inkDim,
              indicatorColor: T.signal,
              indicatorWeight: 2,
              dividerColor: Colors.transparent,
              labelStyle: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 0.3),
              tabs: [
                Tab(text: 'Backend'),
                Tab(text: 'Frontend build'),
                Tab(text: 'Frontend zip'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                BackendTab(connection: connection, loginAs: loginAs),
                FrontendBuildTab(connection: connection),
                FrontendZipTab(connection: connection),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
