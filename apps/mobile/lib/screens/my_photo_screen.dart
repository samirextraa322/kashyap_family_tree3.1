import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../services/genealogy_api_service.dart';
import '../widgets/profile_photo_editor.dart';

/// Just the photo: the one thing this step asks for.
class MyPhotoScreen extends StatelessWidget {
  const MyPhotoScreen({super.key, required this.api, this.initialAsset});

  final GenealogyApiService api;
  final String? initialAsset;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(context.launchText(ne: 'मेरो फोटो', en: 'My photo'))),
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(20), children: [
            ProfilePhotoEditor(
              api: api,
              initialAsset: initialAsset,
              friendly: true,
              onLater: () => Navigator.maybePop(context),
            ),
          ]),
        ),
      );
}
