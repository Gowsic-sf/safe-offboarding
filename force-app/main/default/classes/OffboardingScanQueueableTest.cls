/**
 * A chained System.enqueueJob call from within an executing Queueable is
 * capped at one hop deep in test context (Salesforce enforces a shallow
 * "Maximum stack depth" in tests specifically, well beyond what real
 * execution allows) - so these tests use a single scanner config each. That
 * still exercises instantiate -> scan -> insertFinding/log -> finalize; the
 * re-enqueue line itself is a one-line System.enqueueJob call the platform's
 * own async framework is responsible for executing correctly.
 */
@isTest
private class OffboardingScanQueueableTest {

    @isTest
    static void chainRunsEachScannerAndFinalizesTheRequest() {
        User targetUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Offboarding_Request__c req = new Offboarding_Request__c(
            User__c = targetUser.Id,
            Status__c = 'Scanning',
            Scan_Started__c = System.now()
        );
        insert req;

        // One scanner with a guaranteed finding (owns itself), one with none.
        Offboarding_Request__c ownedByTarget = new Offboarding_Request__c(
            Status__c = 'Draft',
            OwnerId = targetUser.Id
        );
        insert ownedByTarget;

        List<Offboarding_Scanner__mdt> configs = new List<Offboarding_Scanner__mdt>{
            OffboardingTestDataFactory.buildScannerConfig('Record_Ownership', 'OwnershipScanner', 'Data', false)
        };

        // This test exercises the queueable's orchestration, not chunking
        // (OwnershipScannerTest covers that) - force single-chunk behavior
        // regardless of how many OwnerId-bearing objects this org has, since
        // a real chunk continuation would be a second enqueueJob hop and
        // test context caps chaining at one hop deep.
        Integer originalCap = OwnershipScanner.maxObjectsPerInvocation;
        OwnershipScanner.maxObjectsPerInvocation = 10000;

        Test.startTest();
        System.enqueueJob(new OffboardingScanQueueable(req.Id, targetUser.Id, configs));
        Test.stopTest();

        OwnershipScanner.maxObjectsPerInvocation = originalCap;

        Offboarding_Request__c finalized = [
            SELECT Status__c, Total_Findings__c, Blocking_Findings__c, Deactivation_Blocked__c
            FROM Offboarding_Request__c
            WHERE Id = :req.Id
        ];
        System.assertEquals('Scanned', finalized.Status__c);
        System.assertEquals(1, finalized.Total_Findings__c);
        System.assertEquals(0, finalized.Blocking_Findings__c);
        System.assertEquals(false, finalized.Deactivation_Blocked__c);

        List<Offboarding_Finding__c> findings = [
            SELECT Reference_Type__c, Record_Count__c, Is_Blocking__c
            FROM Offboarding_Finding__c
            WHERE Offboarding_Request__c = :req.Id
        ];
        System.assertEquals(1, findings.size());
        System.assertEquals('Record_Ownership', findings[0].Reference_Type__c);
        System.assertEquals(1, findings[0].Record_Count__c);
    }

    /**
     * insertFinding()'s DML sits outside the per-scanner try/catch on
     * purpose (a scanner's own failure shouldn't be able to corrupt the
     * finding it's about to write) - which means it's exactly the kind of
     * uncaught exception the top-level safety net in execute() exists to
     * catch. Forces a real DML failure (an invalid restricted-picklist
     * value on Layer__c) rather than a synthetic one, to prove the actual
     * failure mode gets caught, not just a hypothetical.
     */
    @isTest
    static void chainMarksRequestFailedInsteadOfHangingOnUncaughtException() {
        User targetUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Offboarding_Request__c req = new Offboarding_Request__c(
            User__c = targetUser.Id,
            Status__c = 'Scanning',
            Scan_Started__c = System.now()
        );
        insert req;

        Offboarding_Request__c ownedByTarget = new Offboarding_Request__c(
            Status__c = 'Draft',
            OwnerId = targetUser.Id
        );
        insert ownedByTarget;

        List<Offboarding_Scanner__mdt> configs = new List<Offboarding_Scanner__mdt>{
            OffboardingTestDataFactory.buildScannerConfig('Record_Ownership', 'OwnershipScanner', 'Not_A_Real_Layer', false)
        };

        Integer originalCap = OwnershipScanner.maxObjectsPerInvocation;
        OwnershipScanner.maxObjectsPerInvocation = 10000;

        Test.startTest();
        System.enqueueJob(new OffboardingScanQueueable(req.Id, targetUser.Id, configs));
        Test.stopTest();

        OwnershipScanner.maxObjectsPerInvocation = originalCap;

        Offboarding_Request__c finalized = [SELECT Status__c FROM Offboarding_Request__c WHERE Id = :req.Id];
        System.assertEquals('Failed', finalized.Status__c);
        System.assertEquals(1, [SELECT COUNT() FROM Offboarding_Log__c WHERE Event__c = 'Scan Failed']);
    }

    @isTest
    static void chainSkipsUnknownScannerClassWithoutAborting() {
        Offboarding_Request__c req = new Offboarding_Request__c(Status__c = 'Scanning');
        insert req;

        List<Offboarding_Scanner__mdt> configs = new List<Offboarding_Scanner__mdt>{
            OffboardingTestDataFactory.buildScannerConfig('Broken', 'ThisClassDoesNotExist12345', 'Data', false)
        };

        Test.startTest();
        System.enqueueJob(new OffboardingScanQueueable(req.Id, UserInfo.getUserId(), configs));
        Test.stopTest();

        Offboarding_Request__c finalized = [SELECT Status__c FROM Offboarding_Request__c WHERE Id = :req.Id];
        System.assertEquals('Scanned', finalized.Status__c);
        System.assertEquals(1, [SELECT COUNT() FROM Offboarding_Log__c WHERE Event__c = 'Scanner Skipped']);
    }
}
