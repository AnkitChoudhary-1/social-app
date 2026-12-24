import 'package:cupertino_ui/cupertino_ui.dart';

import 'app/app.dart';
import 'core/push_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PushService.instance.initialize();
  runApp(const SocialApp());
}
