import 'dart:async';
import 'dart:js_interop';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;

import 'model.dart';

bool get desktop => false;

// The browser manages the Secure, HttpOnly credential. JS only persists
// whether this origin should try reconnecting, never an address or token.
const _connectionKey = 'vega.display.auto';
Future<String?> readConnection() async =>
    (await SharedPreferences.getInstance()).getBool(_connectionKey) == true
    ? 'auto'
    : null;
Future<void> writeConnection(String? value) async {
  final store = await SharedPreferences.getInstance();
  if (value == null) {
    await store.remove(_connectionKey);
  } else {
    await store.setBool(_connectionKey, true);
  }
}

int _speechGeneration = 0;
Future<bool> output(String method, Object? value) async {
  if (method == 'vibrate') {
    return web.window.navigator.vibrate((value as int).toJS);
  }
  final generation = ++_speechGeneration;
  final api = web.window.speechSynthesis;
  api.cancel();
  if (value == null) return true;
  if (api.getVoices().toDart.isEmpty) {
    final ready = Completer<void>();
    final changed = ((web.Event event) {
      if (!ready.isCompleted) ready.complete();
    }).toJS;
    api.addEventListener('voiceschanged', changed);
    try {
      await ready.future.timeout(
        const Duration(milliseconds: 800),
        onTimeout: () {},
      );
    } finally {
      api.removeEventListener('voiceschanged', changed);
    }
    if (generation != _speechGeneration) return false;
  }
  for (final voice in api.getVoices().toDart) {
    if (voice.localService &&
        RegExp(r'^zh([-_]|$)', caseSensitive: false).hasMatch(voice.lang)) {
      api.speak(
        web.SpeechSynthesisUtterance(value as String)
          ..lang = voice.lang
          ..voice = voice,
      );
      return true;
    }
  }
  return false; // Never fall back to the browser's default/cloud voice.
}

// Fetch does not disclose the underlying TLS error to browser scripts.
bool trustFailure(Object error) => false;
http.Client client(List<int> _) => http.Client();
Future<LocalHost> startHost(ScreenModel model) =>
    throw UnsupportedError('本机管理仅限 Windows');
