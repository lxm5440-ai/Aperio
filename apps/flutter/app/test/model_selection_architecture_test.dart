import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:operit2/core/model_selection/AgentModelSelectorController.dart';
import 'package:operit2/core/model_selection/ChatModelSelection.dart';
import 'package:operit2/core/model_selection/ModelDisplayName.dart';
import 'package:operit2/core/proxy/generated/CoreProxyModels.g.dart' as core;
import 'package:operit2/data/model_selection/AgentModelSelectorRepository.dart';

/// Guards the first architecture batch: model-selection logic lives in
/// core/data, and the selector's high-refresh state is one container.
void main() {
  const global = core.FunctionModelBinding(
    providerId: 'p1',
    modelId: 'gpt-5-2',
    followsChat: false,
  );

  test('display name formatting is core logic, not widget logic', () {
    expect(formatModelDisplayName('openai/gpt-5-2'), 'Gpt 5.2');
    expect(modelDisplayName('qmodel_38max', listedName: 'Qwen3.8-Max'),
        'Qwen3.8-Max');
    expect(listedModelName('  ', 'x'), isNull);
  });

  test('selection rules: global, fixed, and multi-model', () {
    const follow = ChatModelSelection(globalBinding: global, participants: []);
    expect(follow.canSelectGlobal, isTrue);
    expect(follow.singleBinding, global);
    expect(follow.label, 'Gpt 5.2');

    const fixed = ChatModelSelection(
      globalBinding: global,
      participants: [
        ChatParticipantModel(
          id: 'a',
          name: 'A',
          binding: global,
          followsGlobal: false,
        ),
      ],
    );
    expect(fixed.canSelectGlobal, isFalse);
    expect(fixed.label, startsWith('固定 · '));

    const multi = ChatModelSelection(
      globalBinding: global,
      participants: [
        ChatParticipantModel(
          id: 'a',
          name: 'A',
          binding: global,
          followsGlobal: true,
        ),
        ChatParticipantModel(
          id: 'b',
          name: 'B',
          binding: core.FunctionModelBinding(
            providerId: 'p2',
            modelId: 'other',
            followsChat: false,
          ),
          followsGlobal: true,
        ),
      ],
    );
    expect(multi.singleBinding, isNull);
    expect(multi.label, contains('多模型'));
  });

  test('disallowed chat model rule lives in the repository', () {
    expect(AgentModelSelectorRepository.isDisallowedChatModel('AutoGLM-9B'),
        isTrue);
    expect(AgentModelSelectorRepository.isDisallowedChatModel('gpt-5-2'),
        isFalse);
  });

  testWidgets('controller drives selector expansion without setState',
      (tester) async {
    final controller = AgentModelSelectorController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => Scaffold(
            body: Column(
              children: [
                Text(controller.sectionExpanded ? 'open' : 'closed'),
                Text(controller.expandedProviderId ?? 'none'),
                TextButton(
                  onPressed: controller.toggleSection,
                  child: const Text('toggle'),
                ),
                TextButton(
                  onPressed: () => controller.setExpandedProvider('p1'),
                  child: const Text('expand'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('closed'), findsOneWidget);
    await tester.tap(find.text('toggle'));
    await tester.pump();
    expect(find.text('open'), findsOneWidget);
    await tester.tap(find.text('expand'));
    await tester.pump();
    expect(find.text('p1'), findsOneWidget);
    // Collapsing the section also clears dropdown/provider expansion.
    await tester.tap(find.text('toggle'));
    await tester.pump();
    expect(find.text('closed'), findsOneWidget);
    expect(find.text('none'), findsOneWidget);
  });
}
