import '../remote.dart';
import 'release.dart';

Target get target => Target.web;
bool startHelper(List<String> args) => false;
bool isTrial(List<String> args) => false;
Future<Phase?> afterBoot(List<String> args, Session session) async => null;

class UpdateJob {
  UpdateJob(Session session, String current);
  void cancel() {}
  Future<Release> run(bool update, Progress progress) =>
      throw UnsupportedError('Web follows its host');
}
