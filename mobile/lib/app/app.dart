import 'package:cupertino_ui/cupertino_ui.dart';

import '../features/auth/auth_screen.dart';

class SocialApp extends StatelessWidget {
  const SocialApp({super.key});

  @override
  Widget build(BuildContext context) => const CupertinoApp(
        debugShowCheckedModeBanner: false,
        title: 'Social App',
        home: AuthScreen(),
      );
}
