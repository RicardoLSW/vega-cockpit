import 'package:http/http.dart' as http;

import 'model.dart';

bool get desktop => false;
// Fetch does not disclose the underlying TLS error to browser scripts.
bool trustFailure(Object error) => false;
http.Client client(List<int> _) => http.Client();
Future<LocalHost> startHost(ScreenModel model) =>
    throw UnsupportedError('本机管理仅限 Windows');
