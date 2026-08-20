@isTest
private class UserDeactivationGuardTest {

    @isTest
    static void blocksDeactivationWhenRequestIsBlocking() {
        List<User> users = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (users.isEmpty()) {
            return;
        }
        Id targetUserId = users[0].Id;

        Offboarding_Request__c request = new Offboarding_Request__c(
            User__c = targetUserId,
            Deactivation_Blocked__c = true,
            Blocking_Findings__c = 2,
            Status__c = 'Scanned'
        );
        insert request;

        // The User update is a setup-object DML and the Offboarding_Request__c
        // insert above is not - mixing the two in one transaction throws
        // MIXED_DML_OPERATION regardless of what this test is trying to prove.
        // System.runAs() isolates the User update into its own transaction,
        // same fix used for the Group/GroupMember tests below.
        Database.SaveResult result;
        Test.startTest();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            result = Database.update(new User(Id = targetUserId, IsActive = false), false);
        }
        Test.stopTest();

        System.assertEquals(false, result.isSuccess());
        System.assert(result.getErrors()[0].getMessage().contains('Safe Offboarding'));
    }

    @isTest
    static void doesNotBlockDeactivationWhenNoBlockingRequestExists() {
        List<User> users = [SELECT Id FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (users.isEmpty()) {
            return;
        }
        Id targetUserId = users[0].Id;

        Database.SaveResult result;
        Test.startTest();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            result = Database.update(new User(Id = targetUserId, IsActive = false), false);
        }
        Test.stopTest();

        if (!result.isSuccess()) {
            for (Database.Error err : result.getErrors()) {
                System.assert(
                    !err.getMessage().contains('Safe Offboarding'),
                    'Deactivation should not be blocked by Safe Offboarding when no blocking request exists: ' + err.getMessage()
                );
            }
        }
    }

    @isTest
    static void doesNotEvaluateNonDeactivatingUpdates() {
        List<User> users = [SELECT Id, FirstName FROM User WHERE IsActive = true AND Id != :UserInfo.getUserId() LIMIT 1];
        if (users.isEmpty()) {
            return;
        }
        Id targetUserId = users[0].Id;

        Offboarding_Request__c request = new Offboarding_Request__c(
            User__c = targetUserId,
            Deactivation_Blocked__c = true,
            Blocking_Findings__c = 1,
            Status__c = 'Scanned'
        );
        insert request;

        Database.SaveResult result;
        Test.startTest();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            result = Database.update(
                new User(Id = targetUserId, LastName = users[0].FirstName == null ? 'Test' : users[0].FirstName),
                false
            );
        }
        Test.stopTest();

        System.assertEquals(true, result.isSuccess());
    }

    @isTest
    static void refreshBlockedStateClearsFlagWhenNoOpenBlockingFindingsRemain() {
        Offboarding_Request__c request = new Offboarding_Request__c(
            User__c = UserInfo.getUserId(),
            Deactivation_Blocked__c = true,
            Blocking_Findings__c = 1
        );
        insert request;

        Test.startTest();
        UserDeactivationGuard.refreshBlockedState(new Set<Id>{ request.Id });
        Test.stopTest();

        Offboarding_Request__c updated = [
            SELECT Deactivation_Blocked__c, Blocking_Findings__c
            FROM Offboarding_Request__c
            WHERE Id = :request.Id
        ];
        System.assertEquals(false, updated.Deactivation_Blocked__c);
        System.assertEquals(0, updated.Blocking_Findings__c);
    }

    @isTest
    static void refreshBlockedStateKeepsFlagWhenOpenBlockingFindingRemains() {
        Offboarding_Request__c request = new Offboarding_Request__c(
            User__c = UserInfo.getUserId(),
            Deactivation_Blocked__c = true,
            Blocking_Findings__c = 1
        );
        insert request;
        insert new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Scheduled_Apex_Jobs',
            Layer__c = 'Config',
            Is_Blocking__c = true,
            Status__c = 'Open'
        );

        Test.startTest();
        UserDeactivationGuard.refreshBlockedState(new Set<Id>{ request.Id });
        Test.stopTest();

        Offboarding_Request__c updated = [
            SELECT Deactivation_Blocked__c, Blocking_Findings__c
            FROM Offboarding_Request__c
            WHERE Id = :request.Id
        ];
        System.assertEquals(true, updated.Deactivation_Blocked__c);
        System.assertEquals(1, updated.Blocking_Findings__c);
    }

    @isTest
    static void refreshBlockedStateHandlesEmptyOrNullSafely() {
        Test.startTest();
        UserDeactivationGuard.refreshBlockedState(new Set<Id>());
        UserDeactivationGuard.refreshBlockedState(null);
        Test.stopTest();
    }
}
