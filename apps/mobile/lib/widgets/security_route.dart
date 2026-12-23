import 'package:flutter/material.dart';

import '../localization/launch_copy.dart';
import '../screens/authenticator_screen.dart';
import '../services/genealogy_api_service.dart';

Route<void> securityRoute(GenealogyApiService api) => MaterialPageRoute<void>(
    builder: (context) => AuthenticatorScreen(
        apiService: api,
        enrollmentRequested: true,
        manageCredentials: true,
        child: () => Scaffold(
            appBar: AppBar(
                title: Text(context.launchText(
                    ne: 'सुरक्षा प्रमाणीकरण', en: 'Security verification'))),
            body: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(context.launchText(
                    ne: 'सुरक्षा प्रमाणीकरण पूरा भयो वा तपाईंको खाताका लागि आवश्यक छैन।',
                    en: 'Security verification is complete or is not required for your current account.'))))));
