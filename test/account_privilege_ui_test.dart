// How the profile is marked for the account rights (#328).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moocp/account_privilege_ui.dart';
import 'package:moocp/moodle/account_privileges.dart';

void main() {
  testWidgets('the profile is marked only for established rights', (tester) async {
    Future<void> show(AccountPrivilege privilege) =>
        tester.pumpWidget(MaterialApp(home: Scaffold(body: AccountPrivilegeMarker(privilege))));

    await show(AccountPrivilege.siteAdmin);
    expect(find.text(siteAdminLabel), findsOneWidget);
    expect(find.byIcon(siteAdminIcon), findsOneWidget);
    await show(AccountPrivilege.systemManager);
    expect(find.text(systemManagerNotice), findsOneWidget);
    expect(find.byIcon(siteAdminIcon), findsNothing);
    for (final privilege in [AccountPrivilege.none, AccountPrivilege.unknown]) {
      await show(privilege);
      expect(find.byType(Text), findsNothing, reason: privilege.name);
    }
  });
}
