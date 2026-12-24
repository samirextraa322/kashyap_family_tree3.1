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
                    ne: 'सुरक्षा प्रमाणीकरण', en: 'Extra sign-in check'))),
            body: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(context.launchText(
                    ne: 'सुरक्षा प्रमाणीकरण पूरा भयो वा तपाईंको खाताका लागि आवश्यक छैन।',
                    en: 'Your extra sign-in check is done, or your account does not need it.'))))));
