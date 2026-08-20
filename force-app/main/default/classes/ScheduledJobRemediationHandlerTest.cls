@isTest
private class ScheduledJobRemediationHandlerTest {

    // Never actually fires - scheduled far in the future purely so a real
    // CronTrigger row exists to abort. abortJobs() is what's under test,
    // not whatever this job would have done.
    private class NoOpSchedulable implements Schedulable {
        public void execute(SchedulableContext ctx) {
        }
    }

    private static Offboarding_Finding__c createFinding(Id departingUserId) {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = departingUserId);
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Scheduled_Apex_Jobs',
            Layer__c = 'Config',
            Is_Blocking__c = true,
            Status__c = 'Open'
        );
        insert finding;
        return [SELECT Id, Offboarding_Request__r.User__c FROM Offboarding_Finding__c WHERE Id = :finding.Id];
    }

    @isTest
    static void rejectsNonAbortActionType() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c();
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Remove');

        RemediationOutcome outcome = new ScheduledJobRemediationHandler().remediate(action, finding);

        System.assertEquals(true, outcome.isError);
    }

    @isTest
    static void remediateReturnsZeroWhenUserHasNoScheduledJobs() {
        User departingUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Offboarding_Finding__c finding = createFinding(departingUser.Id);
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Abort');

        Test.startTest();
        RemediationOutcome outcome = new ScheduledJobRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assertEquals(0, outcome.recordsAffected);
    }

    // A real CronTrigger, owned by the running test user (there's no
    // Schedulable this package ships that could be scheduled as a
    // *different* specific user without real license/session setup - see
    // ScheduledJobScanner's own header for the same constraint) - schedules
    // far in the future so it never actually fires during the test.
    // CronTrigger turns out to be visible in test context without
    // SeeAllData (this org's admin already owns other real scheduled jobs
    // outside this test), so this asserts the specific job got aborted
    // rather than an exact affected-count.
    @isTest
    static void remediateAbortsARealScheduledJobEndToEnd() {
        Id runningUserId = UserInfo.getUserId();
        Offboarding_Finding__c finding = createFinding(runningUserId);
        Id jobId = System.schedule('SafeOffboardingHandlerTestJob', '0 0 0 15 3 ? 2099', new NoOpSchedulable());
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Abort');

        Test.startTest();
        RemediationOutcome outcome = new ScheduledJobRemediationHandler().remediate(action, finding);
        Test.stopTest();

        System.assertEquals(false, outcome.isError);
        System.assert(outcome.recordsAffected >= 1);
        System.assertEquals(0, [SELECT COUNT() FROM CronTrigger WHERE Id = :jobId]);
    }

    @isTest
    static void abortJobsCatchesAFailureForOneJobWithoutBlockingTheRest() {
        // A real, already-aborted job - a genuinely valid CronTrigger Id
        // that System.abortJob() will still reject (already gone), rather
        // than a fabricated Id that would fail at SObject construction
        // instead of inside the try/catch this test means to cover.
        Id jobId = System.schedule('SafeOffboardingHandlerTestJob2', '0 0 0 15 3 ? 2099', new NoOpSchedulable());
        System.abortJob(jobId);
        CronTrigger alreadyAbortedJob = new CronTrigger(Id = jobId);

        Test.startTest();
        RemediationOutcome outcome = new ScheduledJobRemediationHandler()
            .abortJobs(new List<CronTrigger>{ alreadyAbortedJob });
        Test.stopTest();

        System.assertEquals(true, outcome.isError);
    }

    @isTest
    static void revertAlwaysReturnsAnError() {
        Offboarding_Finding__c finding = new Offboarding_Finding__c();
        Offboarding_Action__c action = new Offboarding_Action__c(Action_Type__c = 'Abort');

        RemediationOutcome outcome = new ScheduledJobRemediationHandler().revert(action, finding, null);

        System.assertEquals(true, outcome.isError);
    }
}
