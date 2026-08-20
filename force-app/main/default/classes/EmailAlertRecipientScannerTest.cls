@isTest
private class EmailAlertRecipientScannerTest {
  private class AlertsMock implements HttpCalloutMock {
    private String userId;
    AlertsMock(String userId) {
      this.userId = userId;
    }
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      if (!req.getEndpoint().contains('Metadata')) {
        res.setBody(
          '{"records":[' +
            '{"Id":"01Q000000000001AAA","DeveloperName":"Alert_To_User"},' +
            '{"Id":"01Q000000000002AAA","DeveloperName":"Alert_To_Owner"},' +
            '{"Id":"01Q000000000003AAA","DeveloperName":"Alert_To_Other_User"}' +
            '],"done":true,"nextRecordsUrl":null}'
        );
      } else if (req.getEndpoint().contains('01Q000000000001AAA')) {
        res.setBody(
          '{"records":[{"Id":"01Q000000000001AAA","Metadata":{"recipients":[' +
            '{"type":"user","recipient":"' +
            userId +
            '","field":null}' +
            ']}}],"done":true,"nextRecordsUrl":null}'
        );
      } else if (req.getEndpoint().contains('01Q000000000002AAA')) {
        res.setBody(
          '{"records":[{"Id":"01Q000000000002AAA","Metadata":{"recipients":[' +
            '{"type":"owner","recipient":null,"field":null}' +
            ']}}],"done":true,"nextRecordsUrl":null}'
        );
      } else {
        res.setBody(
          '{"records":[{"Id":"01Q000000000003AAA","Metadata":{"recipients":[' +
            '{"type":"user","recipient":"005000000000999AAA","field":null}' +
            ']}}],"done":true,"nextRecordsUrl":null}'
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
  static void scanFindsAlertNamingTheUserAsRecipientButNotOwnerOrOtherUsers() {
    configureNamedCredential();
    Id targetUserId = UserInfo.getUserId();
    Test.setMock(
      HttpCalloutMock.class,
      new AlertsMock(String.valueOf(targetUserId))
    );

    Test.startTest();
    ScanResult result = new EmailAlertRecipientScanner()
      .scan(targetUserId, null);
    Test.stopTest();

    System.assertEquals(true, result.hasFindings());
    System.assertEquals(1, result.recordCount);
    System.assert(result.detailJson.contains('Alert_To_User'));
    System.assert(!result.detailJson.contains('Alert_To_Owner'));
    System.assert(!result.detailJson.contains('Alert_To_Other_User'));
    System.assertEquals(null, result.continuationToken);
  }

  @isTest
  static void scanReturnsEmptyWhenNoAlertNamesTheUser() {
    configureNamedCredential();
    Test.setMock(HttpCalloutMock.class, new EmptyMock());

    Test.startTest();
    ScanResult result = new EmailAlertRecipientScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void scanReturnsErrorWithoutNamedCredentialConfigured() {
    Test.startTest();
    ScanResult result = new EmailAlertRecipientScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(true, result.isError);
  }

  @isTest
  static void scanRequestsMoreChunksWhenCandidateListExceedsCap() {
    configureNamedCredential();
    Id targetUserId = UserInfo.getUserId();
    Test.setMock(
      HttpCalloutMock.class,
      new AlertsMock(String.valueOf(targetUserId))
    );

    Integer originalCap = EmailAlertRecipientScanner.maxRecordsPerInvocation;
    EmailAlertRecipientScanner.maxRecordsPerInvocation = 1;

    Test.startTest();
    ScanResult result = new EmailAlertRecipientScanner()
      .scan(targetUserId, null);
    Test.stopTest();

    EmailAlertRecipientScanner.maxRecordsPerInvocation = originalCap;

    System.assertEquals(true, result.hasMoreChunks());
    System.assertEquals('1', result.continuationToken);
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    EmailAlertRecipientScanner scanner = new EmailAlertRecipientScanner();
    System.assertEquals('Email_Alert_Recipients', scanner.getType());
    System.assertEquals('Metadata', scanner.getLayer());
    System.assertEquals(true, scanner.isBlocking());
    System.assertEquals(true, scanner.requiresCallout());
  }
}
