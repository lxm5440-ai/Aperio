// ignore_for_file: file_names
import 'package:flutter/material.dart';
import '../../main/navigation/AppNavigationModels.dart';
import '../../main/screens/OperitScreens.dart';
import '../../main/screens/ScreenRouteRegistry.dart';

/// 工作台已取消（底部导航去掉）：旧入口直达设置，功能中心在设置首页，
/// 包管理/工作流/角色/记忆在侧边栏，Token 在对话页顶部。
class WorkbenchScreen extends StatefulWidget {
  const WorkbenchScreen({super.key});
  @override
  State<WorkbenchScreen> createState() => _WorkbenchScreenState();
}

class _WorkbenchScreenState extends State<WorkbenchScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final entry = ScreenRouteRegistry.toEntry(
        screen: const SettingsScreenRoute(),
      );
      AppRouterGateway.navigate(
        routeId: entry.routeId,
        args: entry.args,
        source: entry.source,
      );
    });
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}
