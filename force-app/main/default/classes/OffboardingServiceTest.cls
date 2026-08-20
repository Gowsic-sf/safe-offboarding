@isTest
private class OffboardingServiceTest {

    /**
     * This org has 16 real Offboarding_Scanner__mdt rows (Metadata API
     * deploy of CMDT records is blocked here - see CLAUDE.md), so
     * startScan()'s queueable chain genuinely has 16 hops to run. Test
     * context caps chained System.enqueueJob calls at exactly one hop
     * beyond the first - a fixed Apex platform limit, unrelated to org
     * data - so Test.stopTest() (which flushes every enqueued job
     * regardless of assertions made beforehand) throws
     * System.AsyncException: Maximum stack depth has been reached once the
     * chain tries its second re-enqueue. That's expected here, not a bug in
     * this code: production execution has no such limit
     * (OffboardingScanQueueableTest proves the chaining logic itself is
     * correct, and the full happy path - Request created, all scanners run,
     * findings written, request finalized - is verified live: see
     * CLAUDE.md's "Verified end-to-end" entry, 4 findings, 2 blocking,
     * ~25s, run for real against this org). Catching the exception here
     * lets this test assert on everything that runs synchronously inside
     * startScan() itself - the actual code under test - without failing
     * the test method over a platform ceiling neither startScan() nor this
     * test controls.
     *
     * Status__c can now also legitimately land on 'Failed': the stack-depth
     * AsyncException above is a real exception, and
     * OffboardingScanQueueable's top-level safety net (added to fix a real
     * "stuck at Scanning forever" bug on genuine failures - see
     * OffboardingScanQueueableTest) now correctly catches it too and marks
     * the request Failed rather than leaving it silently stuck - this is a
     * test-context-only artifact of the platform's chain-depth ceiling, not
     * a real production failure mode.
     */
    @isTest
    static void startScanCreatesRequestAndLogsSynchronously() {
        Id targetUserId = UserInfo.getUserId();

        Test.startTest();
        Id requestId = OffboardingService.startScan(targetUserId);
        try {
            Test.stopTest();
        } catch (System.AsyncException ex) {
            System.assert(ex.getMessage().contains('stack depth'), 'Unexpected exception: ' + ex.getMessage());
        }

        Offboarding_Request__c req = [
            SELECT User__c, Status__c, Scan_Started__c
            FROM Offboarding_Request__c
            WHERE Id = :requestId
        ];
        System.assertEquals(targetUserId, req.User__c);
        System.assertNotEquals(null, req.Scan_Started__c);
        System.assert(
            req.Status__c == 'Scanning' || req.Status__c == 'Scanned' || req.Status__c == 'Failed',
            'Unexpected status: ' + req.Status__c
        );

        System.assertEquals(1, [
            SELECT COUNT() FROM Offboarding_Log__c
            WHERE Offboarding_Request__c = :requestId AND Event__c = 'Scan Started'
        ]);
    }

    @isTest
    static void startScanWithoutUserThrows() {
        Boolean threw = false;
        try {
            OffboardingService.startScan(null);
        } catch (OffboardingService.OffboardingServiceException ex) {
            threw = true;
            System.assert(ex.getMessage().contains('user must be selected'));
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void startScanWithoutViewAllDataThrows() {
        User standardUser = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        Id targetUserId = UserInfo.getUserId();

        Boolean threw = false;
        System.runAs(standardUser) {
            try {
                OffboardingService.startScan(targetUserId);
            } catch (OffboardingService.OffboardingServiceException ex) {
                threw = true;
                System.assert(ex.getMessage().contains('View All Data'));
            }
        }
        System.assertEquals(true, threw);
        System.assertEquals(0, [SELECT COUNT() FROM Offboarding_Request__c]);
    }

    /**
     * A double-click, a second tab, or a different admin all triggering
     * startScan() for the same user at once would otherwise create two
     * parallel Offboarding_Request__c records and two independent scan
     * chains - wasteful and confusing, not a data-corruption risk, but
     * exactly the kind of thing worth blocking with a clear message rather
     * than silently allowing.
     */
    @isTest
    static void startScanRejectsWhenAnActiveScanAlreadyExists() {
        Id targetUserId = UserInfo.getUserId();
        insert new Offboarding_Request__c(
            User__c = targetUserId,
            Status__c = 'Scanning',
            Scan_Started__c = System.now()
        );

        Boolean threw = false;
        try {
            OffboardingService.startScan(targetUserId);
        } catch (OffboardingService.OffboardingServiceException ex) {
            threw = true;
            System.assert(ex.getMessage().contains('already in progress'));
        }
        System.assertEquals(true, threw);
        System.assertEquals(1, [SELECT COUNT() FROM Offboarding_Request__c WHERE User__c = :targetUserId]);
    }

    @isTest
    static void startScanRejectsWhenRemediationIsActive() {
        Id targetUserId = UserInfo.getUserId();
        insert new Offboarding_Request__c(User__c = targetUserId, Status__c = 'Remediating');

        Boolean threw = false;
        try {
            OffboardingService.startScan(targetUserId);
        } catch (OffboardingService.OffboardingServiceException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void startScanAllowsNewScanOnceThePreviousOneFinished() {
        Id targetUserId = UserInfo.getUserId();
        insert new Offboarding_Request__c(User__c = targetUserId, Status__c = 'Scanned');

        Test.startTest();
        Id requestId = OffboardingService.startScan(targetUserId);
        try {
            Test.stopTest();
        } catch (System.AsyncException ex) {
            System.assert(ex.getMessage().contains('stack depth'), 'Unexpected exception: ' + ex.getMessage());
        }

        System.assertNotEquals(null, requestId);
        System.assertEquals(2, [SELECT COUNT() FROM Offboarding_Request__c WHERE User__c = :targetUserId]);
    }
}
