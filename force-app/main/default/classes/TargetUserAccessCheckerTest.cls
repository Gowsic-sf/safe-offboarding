@isTest
private class TargetUserAccessCheckerTest {

    @isTest
    static void checkAccessReturnsEmptyListForNullTargetUser() {
        List<TargetUserAccessChecker.AccessInfo> results =
            TargetUserAccessChecker.checkAccess(null, new List<String>{ 'Account' });

        System.assertEquals(0, results.size());
    }

    @isTest
    static void checkAccessReturnsEmptyListForEmptyObjectList() {
        List<TargetUserAccessChecker.AccessInfo> results =
            TargetUserAccessChecker.checkAccess(UserInfo.getUserId(), new List<String>());

        System.assertEquals(0, results.size());
    }

    @isTest
    static void checkAccessSkipsUnknownObjectNames() {
        List<TargetUserAccessChecker.AccessInfo> results =
            TargetUserAccessChecker.checkAccess(UserInfo.getUserId(), new List<String>{ 'Not_A_Real_Object__c' });

        System.assertEquals(0, results.size());
    }

    @isTest
    static void checkAccessReturnsFullAccessAndNoMessageForRunningAdminOnAccount() {
        Test.startTest();
        List<TargetUserAccessChecker.AccessInfo> results =
            TargetUserAccessChecker.checkAccess(UserInfo.getUserId(), new List<String>{ 'Account' });
        Test.stopTest();

        System.assertEquals(1, results.size());
        TargetUserAccessChecker.AccessInfo info = results[0];
        System.assertEquals('Account', info.objectApiName);
        System.assertEquals('Account', info.objectLabel);
        System.assertEquals(true, info.hasReadAccess);
        System.assertEquals(true, info.hasEditAccess);
        System.assertEquals(null, info.message);
    }

    @isTest
    static void checkAccessReturnsNoAccessMessageForUserWithoutThePackagePermissionSet() {
        // A freshly-created Standard User, deliberately never assigned
        // Offboarding_Admin/Offboarding_Viewer - Offboarding_Log__c access
        // in this package comes entirely from those permission sets (per
        // the global CLAUDE.md's least-privilege rule, never from a
        // standard profile default), so this is a reliable "known no
        // access" fixture without depending on this org's specific profile
        // configuration for a standard object.
        User plainUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        List<TargetUserAccessChecker.AccessInfo> results =
            TargetUserAccessChecker.checkAccess(plainUser.Id, new List<String>{ 'Offboarding_Log__c' });
        Test.stopTest();

        System.assertEquals(1, results.size());
        TargetUserAccessChecker.AccessInfo info = results[0];
        System.assertEquals(false, info.hasReadAccess);
        System.assertEquals(false, info.hasEditAccess);
        System.assertNotEquals(null, info.message);
        System.assert(info.message.contains(info.objectLabel));
    }

    @isTest
    static void checkAccessHandlesMultipleObjectsInOneCall() {
        Test.startTest();
        List<TargetUserAccessChecker.AccessInfo> results = TargetUserAccessChecker.checkAccess(
            UserInfo.getUserId(), new List<String>{ 'Account', 'Contact' }
        );
        Test.stopTest();

        System.assertEquals(2, results.size());
        Set<String> objectApiNames = new Set<String>();
        for (TargetUserAccessChecker.AccessInfo info : results) {
            objectApiNames.add(info.objectApiName);
        }
        System.assert(objectApiNames.contains('Account'));
        System.assert(objectApiNames.contains('Contact'));
    }

    @isTest
    static void checkAccessMarksNotApplicableInsteadOfNoAccessForObjectsOutsideObjectPermissionsModel() {
        // EmailTemplate/Dashboard aren't governed by the standard CRUD/
        // ObjectPermissions model on any Salesforce org - access to them is
        // controlled by folder sharing and system permissions like "Manage
        // Public Templates" instead, so ObjectPermissions has zero rows for
        // them for every profile and permission set, including this
        // running admin's. Before the fix, that zero-row result was
        // indistinguishable from "target genuinely lacks access" and
        // produced a false "no access" warning for every user checked.
        Test.startTest();
        List<TargetUserAccessChecker.AccessInfo> results =
            TargetUserAccessChecker.checkAccess(UserInfo.getUserId(), new List<String>{ 'EmailTemplate' });
        Test.stopTest();

        System.assertEquals(1, results.size());
        TargetUserAccessChecker.AccessInfo info = results[0];
        System.assertEquals(false, info.checkApplicable);
        System.assertEquals(null, info.hasReadAccess);
        System.assertEquals(null, info.hasEditAccess);
        System.assertNotEquals(null, info.message);
        System.assert(info.message.contains('isn\'t controlled by standard object permissions'));
    }
}
