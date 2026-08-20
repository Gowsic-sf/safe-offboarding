@isTest
private class QueueMembershipRemediationHandlerTest {

    @isTest
    static void removesQueueMembership() {
        Id departingUserId = UserInfo.getUserId();

        // Group/GroupMember are setup objects - inserting them in the same
        // transaction as the non-setup Offboarding_Request__c/Finding below
        // throws MIXED_DML_OPERATION. System.runAs() isolates them into their
        // own transaction, the standard fix for this restriction in tests.
        Group queue = new Group(Name = 'Offboarding Test Queue ' + System.currentTimeMillis(), Type = 'Queue');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert queue;
            insert new GroupMember(GroupId = queue.Id, UserOrGroupId = departingUserId);
        }

        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId);
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Queue_Membership',
            Layer__c = 'Config',
            Is_Blocking__c = true,
            Status__c = 'Open'
        );
        insert finding;
        finding = [SELECT Id, Offboarding_Request__r.User__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];

        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Remove',
            Status__c = 'Planned'
        );

        // The handler's own DML (GroupMember delete) is a setup object too -
        // isolate the call from the non-setup inserts above the same way.
        RemediationOutcome outcome;
        Test.startTest();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            outcome = new QueueMembershipRemediationHandler().remediate(action, finding);
        }
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(1, outcome.recordsAffected);
        System.assertEquals(
            0,
            [SELECT COUNT() FROM GroupMember WHERE GroupId = :queue.Id AND UserOrGroupId = :departingUserId]
        );
    }

    @isTest
    static void rejectsNonRemoveActionType() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c();
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Reassign');

        RemediationOutcome outcome = new QueueMembershipRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
    }

    @isTest
    static void revertReinsertsQueueMembership() {
        Id departingUserId = UserInfo.getUserId();

        Group queue = new Group(Name = 'Offboarding Test Queue ' + System.currentTimeMillis(), Type = 'Queue');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert queue;
            insert new GroupMember(GroupId = queue.Id, UserOrGroupId = departingUserId);
        }

        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId);
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Queue_Membership',
            Layer__c = 'Config',
            Is_Blocking__c = true,
            Status__c = 'Open'
        );
        insert finding;
        finding = [SELECT Id, Offboarding_Request__r.User__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Remove',
            Status__c = 'Planned'
        );

        QueueMembershipRemediationHandler handler = new QueueMembershipRemediationHandler();
        RemediationOutcome remediateOutcome;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            remediateOutcome = handler.remediate(action, finding);
        }
        System.assertEquals(false, remediateOutcome.isError);
        System.assertNotEquals(null, remediateOutcome.snapshotJson);

        RemediationOutcome revertOutcome;
        Test.startTest();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            revertOutcome = handler.revert(action, finding, remediateOutcome.snapshotJson);
        }
        Test.stopTest();

        System.assertEquals(false, revertOutcome.isError);
        System.assertEquals(1, revertOutcome.recordsAffected);
        System.assertEquals(
            1,
            [SELECT COUNT() FROM GroupMember WHERE GroupId = :queue.Id AND UserOrGroupId = :departingUserId]
        );
    }
}
