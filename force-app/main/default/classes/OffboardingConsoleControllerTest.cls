@isTest
private class OffboardingConsoleControllerTest {

    @isTest
    static void getLatestRequestStatusReturnsNullWhenNoRequestExists() {
        OffboardingConsoleController.RequestStatusDto dto =
            OffboardingConsoleController.getLatestRequestStatus(UserInfo.getUserId());

        System.assertEquals(null, dto);
    }

    @isTest
    static void getLatestRequestStatusReturnsNullForNullUserId() {
        OffboardingConsoleController.RequestStatusDto dto = OffboardingConsoleController.getLatestRequestStatus(null);

        System.assertEquals(null, dto);
    }

    @isTest
    static void getLatestRequestStatusReturnsMostRecentRequest() {
        Id targetUserId = UserInfo.getUserId();
        insert new Offboarding_Request__c(
            User__c = targetUserId,
            Status__c = 'Complete',
            Total_Findings__c = 1,
            Blocking_Findings__c = 0,
            Deactivation_Blocked__c = false
        );
        Offboarding_Request__c latest = new Offboarding_Request__c(
            User__c = targetUserId,
            Status__c = 'Scanned',
            Total_Findings__c = 4,
            Blocking_Findings__c = 2,
            Deactivation_Blocked__c = true
        );
        insert latest;

        Test.startTest();
        OffboardingConsoleController.RequestStatusDto dto =
            OffboardingConsoleController.getLatestRequestStatus(targetUserId);
        Test.stopTest();

        System.assertEquals(latest.Id, dto.requestId);
        System.assertEquals('Scanned', dto.status);
        System.assertEquals(4, dto.totalFindings);
        System.assertEquals(2, dto.blockingFindings);
        System.assertEquals(true, dto.deactivationBlocked);
    }

    @isTest
    static void getFindingsReturnsEmptyListForNullRequestId() {
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(null);

        System.assertEquals(0, results.size());
    }

    // getFindings() returns one row per ENABLED SCANNER now, not one row per
    // Offboarding_Finding__c - a scanner with no finding row is either
    // genuinely clean (request finished) or not reached yet (still
    // Scanning). No findings inserted here, so every enabled scanner should
    // come back as either all-Clean or all-Pending depending on request
    // status - see the two tests below.
    @isTest
    static void getFindingsReturnsCleanForEveryScannerWhenRequestFinishedWithNoFindings() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;

        Integer enabledScannerCount = ScannerRegistry.getEnabledScannerConfigs().size();

        Test.startTest();
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(request.Id);
        Test.stopTest();

        System.assertEquals(enabledScannerCount, results.size());
        for (OffboardingConsoleController.FindingDto dto : results) {
            System.assertEquals('Clean', dto.status, 'Expected Clean for finished scan with no findings: ' + dto.referenceType);
            System.assertEquals(null, dto.findingId);
            System.assertNotEquals(null, dto.checkLabel);
        }
    }

    @isTest
    static void getFindingsReturnsPendingForEveryScannerWhileStillScanning() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanning');
        insert request;

        Integer enabledScannerCount = ScannerRegistry.getEnabledScannerConfigs().size();

        Test.startTest();
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(request.Id);
        Test.stopTest();

        System.assertEquals(enabledScannerCount, results.size());
        for (OffboardingConsoleController.FindingDto dto : results) {
            System.assertEquals('Pending', dto.status, 'Expected Pending while still scanning: ' + dto.referenceType);
            System.assertEquals(null, dto.findingId);
        }
    }

    @isTest
    static void getFindingsIncludesHandlerFlagAndLatestPlannedAction() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;

        // Record_Ownership/Approval_Process_Approvers are fixed reference
        // types the real scanner catalog and RemediationHandlerRegistry
        // both key off of (the latter's map is hardcoded Apex, not CMDT) -
        // Record_Ownership has a registered handler, Approval_Process_
        // Approvers permanently doesn't (editing a subscriber's own
        // ApprovalProcess is Metadata-API territory this package
        // deliberately never touches - see RemediationHandlerRegistry's
        // class comment), so this exercises both branches of the hasHandler
        // flag with a "no handler" fixture that won't grow one later.
        Offboarding_Finding__c withHandler = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Planned',
            Record_Count__c = 3,
            Sample_Ids__c = 'a,b,c'
        );
        Offboarding_Finding__c withoutHandler = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Approval_Process_Approvers',
            Layer__c = 'Metadata',
            Is_Blocking__c = true,
            Status__c = 'Open',
            Record_Count__c = 1
        );
        insert new List<Offboarding_Finding__c>{ withHandler, withoutHandler };

        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = withHandler.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Planned',
            Target_User__c = UserInfo.getUserId()
        );
        insert action;

        Integer enabledScannerCount = ScannerRegistry.getEnabledScannerConfigs().size();

        Test.startTest();
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(request.Id);
        Test.stopTest();

        // One row per enabled scanner, not just the two with real finding rows.
        System.assertEquals(enabledScannerCount, results.size());
        Map<String, OffboardingConsoleController.FindingDto> byReferenceType = new Map<String, OffboardingConsoleController.FindingDto>();
        for (OffboardingConsoleController.FindingDto dto : results) {
            byReferenceType.put(dto.referenceType, dto);
        }

        OffboardingConsoleController.FindingDto handlerDto = byReferenceType.get('Record_Ownership');
        System.assertEquals(withHandler.Id, handlerDto.findingId);
        System.assertEquals(true, handlerDto.hasHandler);
        System.assertEquals(action.Id, handlerDto.plannedActionId);
        System.assertEquals('Reassign', handlerDto.plannedActionType);
        System.assertEquals('Planned', handlerDto.plannedActionStatus);
        System.assertEquals(3, handlerDto.recordCount);
        System.assertEquals('a,b,c', handlerDto.sampleIds);
        // Still just Planned, not Completed - nothing to revert yet.
        System.assertEquals(false, handlerDto.actionRevertible);

        OffboardingConsoleController.FindingDto noHandlerDto = byReferenceType.get('Approval_Process_Approvers');
        System.assertEquals(withoutHandler.Id, noHandlerDto.findingId);
        System.assertEquals(false, noHandlerDto.hasHandler);
        System.assertEquals(null, noHandlerDto.plannedActionId);

        // Every other enabled scanner had no finding row and the request has
        // already finished, so it should surface as Clean, never silently
        // absent from the list.
        for (OffboardingConsoleController.FindingDto dto : results) {
            if (dto.referenceType != 'Record_Ownership' && dto.referenceType != 'Approval_Process_Approvers') {
                System.assertEquals('Clean', dto.status, 'Expected Clean for scanner with no finding row: ' + dto.referenceType);
            }
        }
    }

    /**
     * This org has 19 real Offboarding_Scanner__mdt rows, so startScan()'s
     * queueable chain genuinely has 19 hops to run - test context caps
     * chained System.enqueueJob at exactly one hop beyond the first (a fixed
     * Apex platform limit, not a bug), so Test.stopTest() throws
     * System.AsyncException: Maximum stack depth has been reached once the
     * chain re-enqueues a second time. Same expected-exception pattern as
     * OffboardingServiceTest.startScanCreatesRequestAndLogsSynchronously -
     * see that test's comment for the full explanation.
     */
    @isTest
    static void startScanDelegatesToOffboardingService() {
        List<User> users = [SELECT Id FROM User WHERE IsActive = true LIMIT 1];
        Id targetUserId = users.isEmpty() ? UserInfo.getUserId() : users[0].Id;

        Test.startTest();
        Id requestId = OffboardingConsoleController.startScan(targetUserId);
        try {
            Test.stopTest();
        } catch (System.AsyncException ex) {
            System.assert(ex.getMessage().contains('stack depth'), 'Unexpected exception: ' + ex.getMessage());
        }

        System.assertNotEquals(null, requestId);
        Offboarding_Request__c request = [SELECT User__c FROM Offboarding_Request__c WHERE Id = :requestId];
        System.assertEquals(targetUserId, request.User__c);
    }

    @isTest
    static void getRequestHistoryReturnsEmptyListForNullUserId() {
        List<OffboardingConsoleController.RequestStatusDto> history =
            OffboardingConsoleController.getRequestHistory(null);

        System.assertEquals(0, history.size());
    }

    @isTest
    static void getRequestHistoryReturnsEmptyListWhenNoScansExist() {
        List<OffboardingConsoleController.RequestStatusDto> history =
            OffboardingConsoleController.getRequestHistory(UserInfo.getUserId());

        System.assertEquals(0, history.size());
    }

    @isTest
    static void getRequestHistoryReturnsAllRequestsNewestFirstWithDates() {
        Id targetUserId = UserInfo.getUserId();
        Offboarding_Request__c older = new Offboarding_Request__c(
            User__c = targetUserId,
            Status__c = 'Complete',
            Scan_Started__c = System.now().addDays(-2),
            Scan_Completed__c = System.now().addDays(-2).addMinutes(5)
        );
        insert older;
        Offboarding_Request__c newer = new Offboarding_Request__c(
            User__c = targetUserId,
            Status__c = 'Scanned',
            Total_Findings__c = 3,
            Blocking_Findings__c = 1,
            Scan_Started__c = System.now(),
            Scan_Completed__c = System.now().addMinutes(1)
        );
        insert newer;

        Test.startTest();
        List<OffboardingConsoleController.RequestStatusDto> history =
            OffboardingConsoleController.getRequestHistory(targetUserId);
        Test.stopTest();

        System.assertEquals(2, history.size());
        System.assertEquals(newer.Id, history[0].requestId);
        System.assertEquals(3, history[0].totalFindings);
        System.assertEquals(1, history[0].blockingFindings);
        System.assertNotEquals(null, history[0].scanStarted);
        System.assertNotEquals(null, history[0].scanCompleted);
        System.assertEquals(older.Id, history[1].requestId);
    }

    @isTest
    static void getFindingsMarksActionRevertibleWhenCompletedWithSnapshotOrIgnore() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;

        Offboarding_Finding__c completedWithSnapshot = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Resolved'
        );
        Offboarding_Finding__c completedIgnoreNoSnapshot = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Queue_Membership',
            Layer__c = 'Config',
            Is_Blocking__c = true,
            Status__c = 'Ignored'
        );
        // Remove is genuinely, permanently unrevertible (see
        // OwnershipRemediationHandler.deleteOwnedRecords()) - the only
        // completed-but-not-revertible case left once Ignore became
        // revertible too.
        Offboarding_Finding__c completedRemoveNoSnapshot = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Manual_Shares',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Resolved'
        );
        insert new List<Offboarding_Finding__c>{ completedWithSnapshot, completedIgnoreNoSnapshot, completedRemoveNoSnapshot };

        insert new List<Offboarding_Action__c>{
            new Offboarding_Action__c(
                Offboarding_Finding__c = completedWithSnapshot.Id,
                Action_Type__c = 'Reassign',
                Status__c = 'Completed',
                Target_User__c = UserInfo.getUserId(),
                Revert_Snapshot__c = '[{"o":"Account","i":"001000000000000AAA","p":"005000000000000AAA"}]'
            ),
            new Offboarding_Action__c(
                Offboarding_Finding__c = completedIgnoreNoSnapshot.Id,
                Action_Type__c = 'Ignore',
                Status__c = 'Completed'
            ),
            new Offboarding_Action__c(
                Offboarding_Finding__c = completedRemoveNoSnapshot.Id,
                Action_Type__c = 'Remove',
                Status__c = 'Completed',
                Records_Affected__c = 4
            )
        };

        Test.startTest();
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(request.Id);
        Test.stopTest();

        Map<String, OffboardingConsoleController.FindingDto> byReferenceType = new Map<String, OffboardingConsoleController.FindingDto>();
        for (OffboardingConsoleController.FindingDto dto : results) {
            byReferenceType.put(dto.referenceType, dto);
        }
        System.assertEquals(true, byReferenceType.get('Record_Ownership').actionRevertible);
        System.assertEquals(true, byReferenceType.get('Queue_Membership').actionRevertible);
        System.assertEquals(false, byReferenceType.get('Manual_Shares').actionRevertible);
    }

    @isTest
    static void getActionHistoryReturnsEmptyListForNullUserId() {
        List<OffboardingConsoleController.ActionHistoryDto> history =
            OffboardingConsoleController.getActionHistory(null);

        System.assertEquals(0, history.size());
    }

    @isTest
    static void getActionHistoryExcludesPlannedActionsAndOrdersNewestFirst() {
        Id targetUserId = UserInfo.getUserId();
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = targetUserId, Status__c = 'Scanned');
        insert request;

        Offboarding_Finding__c completedFinding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Resolved'
        );
        Offboarding_Finding__c failedFinding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Queue_Membership',
            Layer__c = 'Config',
            Is_Blocking__c = true,
            Status__c = 'Open'
        );
        Offboarding_Finding__c plannedFinding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Manual_Shares',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Planned'
        );
        insert new List<Offboarding_Finding__c>{ completedFinding, failedFinding, plannedFinding };

        Datetime earlier = System.now().addMinutes(-10);
        Datetime later = System.now();
        insert new List<Offboarding_Action__c>{
            new Offboarding_Action__c(
                Offboarding_Finding__c = completedFinding.Id,
                Action_Type__c = 'Reassign',
                Status__c = 'Completed',
                Target_User__c = targetUserId,
                Records_Affected__c = 2,
                Executed_At__c = earlier,
                Revert_Snapshot__c = '[{"o":"Account","i":"001000000000000AAA","p":"005000000000000AAA"}]'
            ),
            new Offboarding_Action__c(
                Offboarding_Finding__c = failedFinding.Id,
                Action_Type__c = 'Remove',
                Status__c = 'Failed',
                Error_Message__c = 'Something went wrong',
                Executed_At__c = later
            ),
            new Offboarding_Action__c(
                Offboarding_Finding__c = plannedFinding.Id,
                Action_Type__c = 'Remove',
                Status__c = 'Planned'
            )
        };

        Test.startTest();
        List<OffboardingConsoleController.ActionHistoryDto> history =
            OffboardingConsoleController.getActionHistory(targetUserId);
        Test.stopTest();

        // Planned excluded entirely - this is a record of what already
        // happened, not a queue.
        System.assertEquals(2, history.size());
        System.assertEquals('Failed', history[0].status);
        System.assertEquals('Queue Membership', history[0].checkLabel);
        System.assertEquals('Something went wrong', history[0].errorMessage);
        System.assertEquals(false, history[0].revertible);
        // Neither action here has Failure_Detail_JSON__c set - both should
        // report no structured detail, not null/error out.
        System.assertEquals(false, history[0].hasFailureDetail);
        System.assertEquals(0, history[0].failureDetailCount);
        System.assertEquals('Completed', history[1].status);
        System.assertEquals('Record Ownership', history[1].checkLabel);
        System.assertEquals(2, history[1].recordsAffected);
        System.assertEquals(true, history[1].revertible);
        System.assertEquals(request.Id, history[1].requestId);
    }

    @isTest
    static void getActionHistoryReportsHasFailureDetailAndCountFromFailureDetailJson() {
        Id targetUserId = UserInfo.getUserId();
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = targetUserId, Status__c = 'Scanned');
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Resolved'
        );
        insert finding;
        insert new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Completed',
            Target_User__c = targetUserId,
            Records_Affected__c = 10,
            Error_Message__c = 'Partially failed: 2 record(s)',
            Failure_Detail_JSON__c = JSON.serialize(new List<Map<String, String>>{
                new Map<String, String>{ 'o' => 'EmailTemplate', 'i' => '00XdN000001TNifUAG', 'r' => 'bad name' },
                new Map<String, String>{ 'o' => 'EmailTemplate', 'i' => '00XdN000001TNigUAG', 'r' => 'bad name' }
            })
        );

        Test.startTest();
        List<OffboardingConsoleController.ActionHistoryDto> history =
            OffboardingConsoleController.getActionHistory(targetUserId);
        Test.stopTest();

        System.assertEquals(1, history.size());
        System.assertEquals(true, history[0].hasFailureDetail);
        System.assertEquals(2, history[0].failureDetailCount);
    }

    @isTest
    static void getActionFailureDetailsReturnsEmptyForNullActionIdOrNoStoredDetail() {
        System.assertEquals(0, OffboardingConsoleController.getActionFailureDetails(null).size());

        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Open'
        );
        insert finding;
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Failed',
            Error_Message__c = 'No target user selected.'
        );
        insert action;

        System.assertEquals(0, OffboardingConsoleController.getActionFailureDetails(action.Id).size());
    }

    @isTest
    static void getActionFailureDetailsParsesTheStoredJsonIntoOneDtoPerEntry() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Resolved'
        );
        insert finding;
        Offboarding_Action__c action = new Offboarding_Action__c(
            Offboarding_Finding__c = finding.Id,
            Action_Type__c = 'Reassign',
            Status__c = 'Completed',
            Records_Affected__c = 10,
            Failure_Detail_JSON__c = JSON.serialize(new List<Map<String, String>>{
                new Map<String, String>{ 'o' => 'EmailTemplate', 'i' => '00XdN000001TNifUAG', 'r' => 'bad name' }
            })
        );
        insert action;

        Test.startTest();
        List<OffboardingConsoleController.ActionFailureDetailDto> details =
            OffboardingConsoleController.getActionFailureDetails(action.Id);
        Test.stopTest();

        System.assertEquals(1, details.size());
        System.assertEquals('EmailTemplate', details[0].objectApiName);
        System.assertEquals('00XdN000001TNifUAG', details[0].recordId);
        System.assertEquals('bad name', details[0].reason);
    }

    @isTest
    static void getActionHistoryIncludesTargetObjectLabelAndIsLatestRequestFlag() {
        Id targetUserId = UserInfo.getUserId();
        Offboarding_Request__c olderRequest = new Offboarding_Request__c(User__c = targetUserId, Status__c = 'Scanned');
        insert olderRequest;
        // Inserted after olderRequest in the same transaction - Id DESC
        // (the tiebreaker getActionHistory()'s own latest-request lookup
        // uses) reliably orders this one after, same technique already
        // relied on elsewhere in this file for "older"/"latest" fixtures.
        Offboarding_Request__c latestRequest = new Offboarding_Request__c(User__c = targetUserId, Status__c = 'Scanned');
        insert latestRequest;

        Offboarding_Finding__c olderFinding = new Offboarding_Finding__c(
            Offboarding_Request__c = olderRequest.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Resolved'
        );
        Offboarding_Finding__c latestFinding = new Offboarding_Finding__c(
            Offboarding_Request__c = latestRequest.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Resolved'
        );
        insert new List<Offboarding_Finding__c>{ olderFinding, latestFinding };

        insert new List<Offboarding_Action__c>{
            new Offboarding_Action__c(
                Offboarding_Finding__c = olderFinding.Id,
                Action_Type__c = 'Reassign',
                Status__c = 'Completed',
                Target_User__c = targetUserId,
                Target_Object_Type__c = 'Account',
                Records_Affected__c = 1,
                Executed_At__c = System.now().addMinutes(-30),
                Revert_Snapshot__c = '[{"o":"Account","i":"001000000000000AAA","p":"005000000000000AAA"}]'
            ),
            new Offboarding_Action__c(
                Offboarding_Finding__c = latestFinding.Id,
                Action_Type__c = 'Reassign',
                Status__c = 'Completed',
                Target_User__c = targetUserId,
                Target_Object_Type__c = 'Contact',
                Records_Affected__c = 2,
                Executed_At__c = System.now(),
                Revert_Snapshot__c = '[{"o":"Contact","i":"003000000000000AAA","p":"005000000000000AAA"}]'
            )
        };

        Test.startTest();
        List<OffboardingConsoleController.ActionHistoryDto> history = OffboardingConsoleController.getActionHistory(targetUserId);
        Test.stopTest();

        System.assertEquals(2, history.size());
        System.assertEquals('Contact', history[0].targetObjectType);
        System.assertEquals('Contact', history[0].targetObjectLabel);
        System.assertEquals(true, history[0].isLatestRequest);
        System.assertEquals('Account', history[1].targetObjectType);
        System.assertEquals('Account', history[1].targetObjectLabel);
        System.assertEquals(false, history[1].isLatestRequest);
    }

    @isTest
    static void getFindingsParsesObjectBreakdownFromFlatCountMap() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Open',
            Detail_JSON__c = '{"Account":120,"Contact":85}'
        );
        insert finding;

        Test.startTest();
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(request.Id);
        Test.stopTest();

        OffboardingConsoleController.FindingDto dto = findByReferenceType(results, 'Record_Ownership');
        System.assertEquals(2, dto.objectBreakdown.size());
        // Sorted by count descending - Account (120) before Contact (85).
        System.assertEquals('Account', dto.objectBreakdown[0].objectApiName);
        System.assertEquals('Account', dto.objectBreakdown[0].objectLabel);
        System.assertEquals(120, dto.objectBreakdown[0].recordCount);
        System.assertEquals('Contact', dto.objectBreakdown[1].objectApiName);
        System.assertEquals(85, dto.objectBreakdown[1].recordCount);
    }

    @isTest
    static void getFindingsObjectBreakdownFallsBackToRawKeyForUnknownObjectName() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Open',
            Detail_JSON__c = '{"Not_A_Real_Object__c":7}'
        );
        insert finding;

        Test.startTest();
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(request.Id);
        Test.stopTest();

        OffboardingConsoleController.FindingDto dto = findByReferenceType(results, 'Record_Ownership');
        System.assertEquals(1, dto.objectBreakdown.size());
        System.assertEquals('Not_A_Real_Object__c', dto.objectBreakdown[0].objectLabel);
        System.assertEquals(7, dto.objectBreakdown[0].recordCount);
    }

    @isTest
    static void getFindingsObjectBreakdownIsEmptyForArrayShapedDetailJson() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;
        // Assignment_Rules is one of the array-shaped scanners (a JSON list
        // of matching rule names, not an object->count map) - used instead
        // of Apex_Hardcoded_Ids/Flow_Hardcoded_Ids/Email_Alert_Recipients,
        // none of which have a real enabled Offboarding_Scanner__mdt record
        // in this org, so a finding with that Reference_Type__c would never
        // surface in getFindings() results at all (see that method's own
        // comment on why it's keyed off the live scanner catalog).
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Assignment_Rules',
            Layer__c = 'Metadata',
            Is_Blocking__c = false,
            Status__c = 'Open',
            Detail_JSON__c = '["Case.MyAssignmentRule"]'
        );
        insert finding;

        Test.startTest();
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(request.Id);
        Test.stopTest();

        OffboardingConsoleController.FindingDto dto = findByReferenceType(results, 'Assignment_Rules');
        System.assertEquals(0, dto.objectBreakdown.size());
    }

    @isTest
    static void getFindingsObjectBreakdownIsEmptyWhenDetailJsonIsNull() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Direct_Reports',
            Layer__c = 'Config',
            Is_Blocking__c = true,
            Status__c = 'Open'
        );
        insert finding;

        Test.startTest();
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(request.Id);
        Test.stopTest();

        OffboardingConsoleController.FindingDto dto = findByReferenceType(results, 'Direct_Reports');
        System.assertEquals(0, dto.objectBreakdown.size());
    }

    @isTest
    static void getFindingsSurfacesIndependentPerObjectActionState() {
        Offboarding_Request__c request = new Offboarding_Request__c(User__c = UserInfo.getUserId(), Status__c = 'Scanned');
        insert request;
        Offboarding_Finding__c finding = new Offboarding_Finding__c(
            Offboarding_Request__c = request.Id,
            Reference_Type__c = 'Record_Ownership',
            Layer__c = 'Data',
            Is_Blocking__c = false,
            Status__c = 'Planned',
            Detail_JSON__c = '{"Account":120,"Contact":85}'
        );
        insert finding;
        insert new List<Offboarding_Action__c>{
            new Offboarding_Action__c(
                Offboarding_Finding__c = finding.Id,
                Action_Type__c = 'Reassign',
                Status__c = 'Planned',
                Target_User__c = UserInfo.getUserId(),
                Target_Object_Type__c = 'Account'
            ),
            new Offboarding_Action__c(
                Offboarding_Finding__c = finding.Id,
                Action_Type__c = 'Remove',
                Status__c = 'Completed',
                Records_Affected__c = 85,
                Target_Object_Type__c = 'Contact'
            )
        };

        Test.startTest();
        List<OffboardingConsoleController.FindingDto> results = OffboardingConsoleController.getFindings(request.Id);
        Test.stopTest();

        OffboardingConsoleController.FindingDto dto = findByReferenceType(results, 'Record_Ownership');
        // Per-object actions, not a single whole-finding action - the
        // finding-level plannedAction fields stay null.
        System.assertEquals(null, dto.plannedActionId);

        Map<String, OffboardingConsoleController.ObjectBreakdownDto> byObject =
            new Map<String, OffboardingConsoleController.ObjectBreakdownDto>();
        for (OffboardingConsoleController.ObjectBreakdownDto entry : dto.objectBreakdown) {
            byObject.put(entry.objectApiName, entry);
        }

        OffboardingConsoleController.ObjectBreakdownDto accountEntry = byObject.get('Account');
        System.assertEquals('Reassign', accountEntry.plannedActionType);
        System.assertEquals('Planned', accountEntry.plannedActionStatus);
        System.assertEquals(false, accountEntry.actionRevertible);

        OffboardingConsoleController.ObjectBreakdownDto contactEntry = byObject.get('Contact');
        System.assertEquals('Remove', contactEntry.plannedActionType);
        System.assertEquals('Completed', contactEntry.plannedActionStatus);
        // No Revert_Snapshot__c was set on this fixture - matches
        // OwnershipRemediationHandler's real Remove path, which never
        // captures one.
        System.assertEquals(false, contactEntry.actionRevertible);
    }

    private static OffboardingConsoleController.FindingDto findByReferenceType(
        List<OffboardingConsoleController.FindingDto> results, String referenceType
    ) {
        for (OffboardingConsoleController.FindingDto dto : results) {
            if (dto.referenceType == referenceType) {
                return dto;
            }
        }
        return null;
    }
}
