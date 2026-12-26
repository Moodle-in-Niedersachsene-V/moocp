// How the app shows the instance-wide rights of an account (#328). The colour
// differs on purpose from the red of the test build (testbetrieb_rahmen.dart)
// and from warnings and errors.
import 'package:material_ui/material_ui.dart';

import 'moodle/account_privileges.dart';

const siteAdminColor = Color(0xFF6A1B9A);
const siteAdminLabel = 'Website-Administration';
const siteAdminIcon = Icons.admin_panel_settings;

/// The mark or notice for one profile; nothing for "none" and "unknown".
class AccountPrivilegeMarker extends StatelessWidget {
  const AccountPrivilegeMarker(this.privilege, {super.key});

  final AccountPrivilege privilege;

  @override
  Widget build(BuildContext context) => switch (privilege) {
        AccountPrivilege.siteAdmin => const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Material(
              color: siteAdminColor,
              borderRadius: BorderRadius.all(Radius.circular(6)),
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 6, horizontal: 10),
                child: Row(
                  children: [
                    Icon(siteAdminIcon, color: Colors.white, size: 18),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        siteAdminLabel,
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        AccountPrivilege.systemManager => const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 18),
                SizedBox(width: 8),
                Expanded(child: Text(systemManagerNotice)),
              ],
            ),
          ),
        AccountPrivilege.none || AccountPrivilege.unknown => const SizedBox.shrink(),
      };
}

/// The one-time warning after a sign-in with site administration.
Future<void> showSiteAdminWarning(BuildContext context, {String? profileName}) => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        icon: const Icon(siteAdminIcon, color: siteAdminColor, size: 40),
        title: Text(profileName == null ? siteAdminLabel : '$siteAdminLabel – $profileName'),
        content: const SizedBox(
          width: 440,
          child: Text(
            '$siteAdminWarning\n\n'
            'moocp bleibt wie gewohnt nutzbar. Änderungen gelten mit den Rechten dieses Kontos '
            'auf der ganzen Moodle-Instanz.',
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Verstanden'))],
      ),
    );
