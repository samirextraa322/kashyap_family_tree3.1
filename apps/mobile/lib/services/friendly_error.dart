import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'genealogy_api_service.dart';

/// Turns any failure into plain words with a next step, in one language.
/// Server texts are technical and English only, so they are never shown.
String friendlyError(Object error, {required bool nepali}) {
  String say(String ne, String en) => nepali ? ne : en;
  if (isConnectionProblem(error)) {
    return say('इन्टरनेट जडान भएन। जडान जाँचेर फेरि प्रयास गर्नुहोस्।',
        'No connection. Check your internet and try again.');
  }
  if (error is ApiRequestException &&
      error.errorCode == 'MINOR_BIRTH_DATE_LOCKED') {
    return say(
        'तपाईंको मितिअनुसार तपाईं १८ वर्ष नपुगेको हुनुहुन्छ, त्यसैले यो तपाईं आफैँ बदल्न सक्नुहुन्न। मिति गलत भए आफ्नो शाखाको एडमिनलाई सच्याउन भन्नुहोस्।',
        'Your date says you are under 18, so you cannot change it yourself. If it is wrong, ask your branch admin to correct it.');
  }
  if (error is ApiRequestException &&
      error.errorCode == 'ADDITION_DOES_NOT_FIT') {
    return say(
        'यो विवरण वंशवृक्षमा पहिले नै भएको कुरासँग मिलेन। एक पटक फेरि हेर्नुहोस्।',
        'This does not match what is already in the tree. Please look at it once more.');
  }
  if (error is ApiRequestException &&
      error.errorCode == 'ADDITION_ALREADY_WAITING') {
    return say('यो व्यक्ति थप्न तपाईंले पहिले नै अनुरोध गर्नुभएको छ। पुष्टि हुन बाँकी छ।',
        'You already asked to add this person. It is waiting to be confirmed.');
  }
  if (error is ApiRequestException &&
      error.errorCode == 'WAITING_PERSON_ADDED') {
    return say(
        'उहाँ वंशवृक्षमा थपिइसक्नुभयो। वंशवृक्ष फेरि खोलेर त्यहीँबाट थप्नुहोस्।',
        'They are in the family tree now. Open the tree again and add from there.');
  }
  if (error is ApiRequestException &&
      error.errorCode == 'WAITING_PERSON_CLOSED') {
    return say(
        'जसमा थप्दै हुनुहुन्थ्यो, उहाँ अब पर्खाइमा हुनुहुन्न। वंशवृक्ष फेरि खोल्नुहोस्।',
        'The person you are adding to is not waiting any more. Open the tree again.');
  }
  if (error is ApiRequestException &&
      error.errorCode == 'TOO_MANY_OPEN_ADDITIONS') {
    return say(
        'धेरै अनुरोध पुष्टि हुन बाँकी छन्। केही पुष्टि भएपछि फेरि थप्नुहोस्।',
        'Many of your additions are still waiting to be confirmed. Add more after some are done.');
  }
  return switch (failureStatus(error)) {
    400 || 422 => say('यो विवरण स्वीकार भएन। जाँचेर फेरि प्रयास गर्नुहोस्।',
        'Something here was not accepted. Check it and try again.'),
    401 => say('तपाईंको साइन इन सकिएको छ। फेरि साइन इन गर्नुहोस्।',
        'Your sign-in has ended. Please sign in again.'),
    403 => say('तपाईंलाई यो गर्ने अनुमति छैन।',
        'You do not have permission to do this.'),
    404 || 410 => say('यो अब उपलब्ध छैन।', 'This is no longer available.'),
    409 => say('यो अरू कसैले परिवर्तन गरेको छ। नयाँ विवरण हेरेर फेरि प्रयास गर्नुहोस्।',
        'This was changed in the meantime. Refresh and try again.'),
    413 => say('यो फाइल धेरै ठूलो छ। सानो फाइल छान्नुहोस्।',
        'This file is too large. Choose a smaller one.'),
    415 => say('यस्तो फाइल मिल्दैन। अर्को फाइल छान्नुहोस्।',
        'This type of file does not work. Choose another one.'),
    429 => say('धेरै पटक प्रयास भयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
        'Too many tries. Wait a little and try again.'),
    final status? when status >= 500 => say(
        'हाम्रो तर्फबाट समस्या भयो। केही समयपछि फेरि प्रयास गर्नुहोस्।',
        'Something went wrong on our side. Try again in a little while.'),
    _ => say('यो काम पूरा भएन। फेरि प्रयास गर्नुहोस्।',
        'That did not work. Please try again.'),
  };
}

/// The request never got an answer, so nothing the person typed is at fault.
bool isConnectionProblem(Object error) =>
    error is SocketException ||
    error is http.ClientException ||
    error is TimeoutException;

/// The server's status for a failed request, when there was an answer.
int? failureStatus(Object error) {
  if (error is ApiRequestException) {
    return error.statusCode;
  }
  // Older calls put the status in brackets at the end of the message.
  final match = RegExp(r'\((\d{3})\)$').firstMatch(error.toString());
  return match == null ? null : int.parse(match[1]!);
}

/// Said when an answer or a change could not leave the phone. What was typed
/// stays on the screen.
String offlineMessage({required bool nepali}) => nepali
    ? 'तपाईं अफलाइन हुनुहुन्छ। इन्टरनेट आएपछि फेरि प्रयास गर्नुहोस्।'
    : 'You are offline. Try again when you have internet.';
