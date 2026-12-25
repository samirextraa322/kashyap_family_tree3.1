import 'package:flutter/material.dart';

import '../services/genealogy_api_service.dart';
import '../services/relative_invitations.dart';

/// Shows [child], the way to the admin's invitation code, only while such a
/// code waits for this account.
class WhenCodeWaits extends StatefulWidget {
  const WhenCodeWaits({super.key, required this.api, required this.child});
  final GenealogyApiService api;
  final Widget child;

  @override
  State<WhenCodeWaits> createState() => _WhenCodeWaitsState();
}

class _WhenCodeWaitsState extends State<WhenCodeWaits> {
  late final Future<bool> _waiting = widget.api.adminCodeWaiting();

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
      future: _waiting,
      builder: (context, answer) =>
          answer.data == true ? widget.child : const SizedBox.shrink());
}
