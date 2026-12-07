import 'package:accordkit/accordkit.dart';
import 'package:bonfire/features/member/utils/permissions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('accordEffectivePermissions', () {
    final roles = [
      AccordRole(
        id: 'everyone',
        position: 0,
        permissions: [AccordPermission.sendMessages],
      ),
      AccordRole(
        id: 'moderator',
        position: 5,
        permissions: [AccordPermission.manageMessages],
      ),
    ];

    test('grants instance administrators the administrator bypass', () {
      final permissions = accordEffectivePermissions(
        space: AccordSpace(id: 'space'),
        selfMember: AccordMember(userId: 'self'),
        roles: roles,
        currentUserId: 'self',
        currentUserIsAdmin: true,
      );

      expect(permissions, {AccordPermission.administrator});
    });

    test('role preview suppresses the instance-administrator bypass', () {
      final permissions = accordEffectivePermissions(
        space: AccordSpace(id: 'space'),
        selfMember: AccordMember(userId: 'self'),
        roles: roles,
        currentUserId: 'self',
        currentUserIsAdmin: true,
        previewRoleId: 'moderator',
      );

      expect(permissions, {
        AccordPermission.sendMessages,
        AccordPermission.manageMessages,
      });
    });
  });

  group('canManageSpaceSettings', () {
    test('returns false when perms is empty', () {
      expect(canManageSpaceSettings({}), isFalse);
    });

    test('returns true when banMembers is granted', () {
      expect(canManageSpaceSettings({AccordPermission.banMembers}), isTrue);
    });

    test('returns true when moderateMembers is granted', () {
      expect(
        canManageSpaceSettings({AccordPermission.moderateMembers}),
        isTrue,
      );
    });

    test('returns true when manageSpace is granted', () {
      expect(canManageSpaceSettings({AccordPermission.manageSpace}), isTrue);
    });

    test('returns true when manageRoles is granted', () {
      expect(canManageSpaceSettings({AccordPermission.manageRoles}), isTrue);
    });

    test('returns true when viewAuditLog is granted', () {
      expect(canManageSpaceSettings({AccordPermission.viewAuditLog}), isTrue);
    });

    test('returns true when administrator is granted (implies all)', () {
      expect(canManageSpaceSettings({AccordPermission.administrator}), isTrue);
    });

    test('returns false when only unrelated permissions are present', () {
      expect(
        canManageSpaceSettings({
          AccordPermission.sendMessages,
          AccordPermission.createInvites,
        }),
        isFalse,
      );
    });
  });

  group('accordCanModerateMember', () {
    final roles = [
      AccordRole(id: 'everyone', position: 0),
      AccordRole(id: 'helper', position: 2),
      AccordRole(id: 'mod', position: 5),
      AccordRole(id: 'admin', position: 10),
    ];
    final space = AccordSpace(id: 's1', ownerId: 'owner', roles: roles);

    test('higher role outranks lower role and plain member', () {
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'u-mod', roles: ['mod']),
          targetMember: AccordMember(userId: 'u-helper', roles: ['helper']),
          roles: roles,
          currentUserId: 'u-mod',
          targetUserId: 'u-helper',
        ),
        isTrue,
      );
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'u-mod', roles: ['mod']),
          targetMember: AccordMember(userId: 'u-plain'),
          roles: roles,
          currentUserId: 'u-mod',
          targetUserId: 'u-plain',
        ),
        isTrue,
      );
    });

    test('blocks lateral, upward, and owner targets for non-admins', () {
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'u-mod', roles: ['mod']),
          targetMember: AccordMember(userId: 'u-mod2', roles: ['mod']),
          roles: roles,
          currentUserId: 'u-mod',
          targetUserId: 'u-mod2',
        ),
        isFalse,
      );
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'u-mod', roles: ['mod']),
          targetMember: AccordMember(userId: 'u-admin', roles: ['admin']),
          roles: roles,
          currentUserId: 'u-mod',
          targetUserId: 'u-admin',
        ),
        isFalse,
      );
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'u-admin', roles: ['admin']),
          targetMember: AccordMember(userId: 'owner'),
          roles: roles,
          currentUserId: 'u-admin',
          targetUserId: 'owner',
        ),
        isFalse,
      );
    });

    test('owner, instance admin, and self pass hierarchy', () {
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'owner'),
          targetMember: AccordMember(userId: 'u-admin', roles: ['admin']),
          roles: roles,
          currentUserId: 'owner',
          targetUserId: 'u-admin',
        ),
        isTrue,
      );
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'u-inst'),
          targetMember: AccordMember(userId: 'owner'),
          roles: roles,
          currentUserId: 'u-inst',
          targetUserId: 'owner',
          currentUserIsAdmin: true,
        ),
        isTrue,
      );
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'u-mod', roles: ['mod']),
          targetMember: AccordMember(userId: 'u-mod', roles: ['mod']),
          roles: roles,
          currentUserId: 'u-mod',
          targetUserId: 'u-mod',
        ),
        isTrue,
      );
    });

    test('role preview uses preview role position instead of admin bypass', () {
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'owner'),
          targetMember: AccordMember(userId: 'u-admin', roles: ['admin']),
          roles: roles,
          currentUserId: 'owner',
          targetUserId: 'u-admin',
          currentUserIsAdmin: true,
          previewRoleId: 'mod',
        ),
        isFalse,
      );
      expect(
        accordCanModerateMember(
          space: space,
          selfMember: AccordMember(userId: 'owner'),
          targetMember: AccordMember(userId: 'u-helper', roles: ['helper']),
          roles: roles,
          currentUserId: 'owner',
          targetUserId: 'u-helper',
          currentUserIsAdmin: true,
          previewRoleId: 'mod',
        ),
        isTrue,
      );
    });
  });
}
