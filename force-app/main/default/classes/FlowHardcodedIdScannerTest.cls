@isTest
private class FlowHardcodedIdScannerTest {
  private class FlowsMock implements HttpCalloutMock {
    private String userId;
    FlowsMock(String userId) {
      this.userId = userId;
    }
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      if (!req.getEndpoint().contains('Metadata')) {
        res.setBody(
          '{"records":[' +
            '{"Id":"301000000000001AAA","MasterLabel":"Flow With Reference"},' +
            '{"Id":"301000000000002AAA","MasterLabel":"Clean Flow"}' +
            '],"done":true,"nextRecordsUrl":null}'
        );
      } else if (req.getEndpoint().contains('301000000000001AAA')) {
        res.setBody(
          '{"records":[{"Id":"301000000000001AAA","Metadata":{"defaultValue":"' +
            userId +
            '"}}],' +
            '"done":true,"nextRecordsUrl":null}'
        );
      } else {
        res.setBody(
          '{"records":[{"Id":"301000000000002AAA","Metadata":{"defaultValue":"unrelated"}}],' +
          '"done":true,"nextRecordsUrl":null}'
        );
      }
      return res;
    }
  }

  private class EmptyMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      res.setBody('{"records":[],"done":true,"nextRecordsUrl":null}');
      return res;
    }
  }

  private static void configureNamedCredential() {
    insert new Offboarding_Config__c(
      SetupOwnerId = UserInfo.getOrganizationId(),
      Callout_Reference_Name__c = 'Safe_Offboarding_Named_Credential'
    );
  }

  @isTest
  static void scanFindsFlowReferencingTheUser() {
    configureNamedCredential();
    Id targetUserId = UserInfo.getUserId();
    Test.setMock(
      HttpCalloutMock.class,
      new FlowsMock(String.valueOf(targetUserId))
    );

    Test.startTest();
    ScanResult result = new FlowHardcodedIdScanner().scan(targetUserId, null);
    Test.stopTest();

    System.assertEquals(true, result.hasFindings());
    System.assertEquals(1, result.recordCount);
    System.assert(result.detailJson.contains('Flow With Reference'));
    System.assertEquals(null, result.continuationToken);
  }

  @isTest
  static void scanReturnsEmptyWhenNoFlowReferencesTheUser() {
    configureNamedCredential();
    Test.setMock(HttpCalloutMock.class, new EmptyMock());

    Test.startTest();
    ScanResult result = new FlowHardcodedIdScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void scanReturnsErrorWithoutNamedCredentialConfigured() {
    Test.startTest();
    ScanResult result = new FlowHardcodedIdScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(true, result.isError);
    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void scanRequestsMoreChunksWhenCandidateListExceedsCap() {
    configureNamedCredential();
    Id targetUserId = UserInfo.getUserId();
    Test.setMock(
      HttpCalloutMock.class,
      new FlowsMock(String.valueOf(targetUserId))
    );

    Integer originalCap = FlowHardcodedIdScanner.maxRecordsPerInvocation;
    FlowHardcodedIdScanner.maxRecordsPerInvocation = 1;

    Test.startTest();
    ScanResult result = new FlowHardcodedIdScanner().scan(targetUserId, null);
    Test.stopTest();

    FlowHardcodedIdScanner.maxRecordsPerInvocation = originalCap;

    System.assertEquals(true, result.hasMoreChunks());
    System.assertEquals('1', result.continuationToken);
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    FlowHardcodedIdScanner scanner = new FlowHardcodedIdScanner();
    System.assertEquals('Flow_Hardcoded_Ids', scanner.getType());
    System.assertEquals('Metadata', scanner.getLayer());
    System.assertEquals(true, scanner.isBlocking());
    System.assertEquals(true, scanner.requiresCallout());
  }
}
