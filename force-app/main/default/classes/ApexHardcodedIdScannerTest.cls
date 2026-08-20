@isTest
private class ApexHardcodedIdScannerTest {
  private class ApexBodiesMock implements HttpCalloutMock {
    private String userId;
    ApexBodiesMock(String userId) {
      this.userId = userId;
    }
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      if (req.getEndpoint().contains('ApexTrigger')) {
        res.setBody(
          '{"records":[{"Name":"CleanTrigger","Body":"trigger CleanTrigger on Account (before insert) {}"}],' +
          '"done":true,"nextRecordsUrl":null}'
        );
      } else {
        res.setBody(
          '{"records":[{"Name":"HasHardcodedId","Body":"Id x = \'' +
            userId +
            '\';"}],' +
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
  static void scanFindsApexClassReferencingTheUser() {
    configureNamedCredential();
    Id targetUserId = UserInfo.getUserId();
    Test.setMock(
      HttpCalloutMock.class,
      new ApexBodiesMock(String.valueOf(targetUserId))
    );

    Test.startTest();
    ScanResult result = new ApexHardcodedIdScanner().scan(targetUserId, null);
    Test.stopTest();

    System.assertEquals(true, result.hasFindings());
    System.assertEquals(1, result.recordCount);
    System.assert(result.detailJson.contains('HasHardcodedId'));
  }

  @isTest
  static void scanReturnsEmptyWhenNoApexReferencesTheUser() {
    configureNamedCredential();
    Test.setMock(HttpCalloutMock.class, new EmptyMock());

    Test.startTest();
    ScanResult result = new ApexHardcodedIdScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void scanReturnsErrorWithoutNamedCredentialConfigured() {
    Test.startTest();
    ScanResult result = new ApexHardcodedIdScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(true, result.isError);
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    ApexHardcodedIdScanner scanner = new ApexHardcodedIdScanner();
    System.assertEquals('Apex_Hardcoded_Ids', scanner.getType());
    System.assertEquals('Metadata', scanner.getLayer());
    System.assertEquals(false, scanner.isBlocking());
    System.assertEquals(true, scanner.requiresCallout());
  }
}
