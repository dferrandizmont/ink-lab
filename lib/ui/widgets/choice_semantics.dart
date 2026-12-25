import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// What a screen reader gets from one option of a "choose one" group, in place
/// of the semantics of [child].
///
/// The state is `checked`, which TalkBack reads as a radio button. VoiceOver
/// says nothing for it inside an exclusive group, so iOS gets `selected` too;
/// only iOS, or TalkBack would say the state twice.
class ChoiceSemantics extends StatelessWidget {
  const ChoiceSemantics({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
    this.enabled,
  });

  final String label;
  final bool selected;

  /// What choosing the option does. The tap of [child] is left out with the
  /// rest of its semantics, so it must be given here as well.
  final VoidCallback? onTap;

  /// `null` when the option can never be disabled.
  final bool? enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: selected,
    selected: defaultTargetPlatform == TargetPlatform.iOS ? selected : null,
    button: true,
    enabled: enabled,
    label: label,
    onTap: onTap,
    excludeSemantics: true,
    child: child,
  );
}
