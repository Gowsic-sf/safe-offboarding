@isTest
private class ApprovalProcessScannerTest {
  private class SubmitMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      res.setBody(
        '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns="http://soap.sforce.com/2006/04/metadata">' +
        '<soapenv:Body><retrieveResponse><result><done>false</done><id>09SFAKE0003</id></result></retrieveResponse></soapenv:Body></soapenv:Envelope>'
      );
      return res;
    }
  }

  private class DoneMockWithMatch implements HttpCalloutMock {
    private String username;
    DoneMockWithMatch(String username) {
      this.username = username;
    }
    public HttpResponse respond(HttpRequest req) {
      Compression.ZipWriter writer = new Compression.ZipWriter();
      writer.addEntry(
        'unpackaged/approvalProcesses/Account.Discount_Approval.approvalProcess',
        Blob.valueOf(
          '<?xml version="1.0" encoding="UTF-8"?><ApprovalProcess xmlns="http://soap.sforce.com/2006/04/metadata">' +
            '<approvalStep><assignedApprover><approver><type>user</type><name>' +
            username +
            '</name></approver></assignedApprover></approvalStep>' +
            '</ApprovalProcess>'
        )
      );
      String base64Zip = EncodingUtil.base64Encode(writer.getArchive());

      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      res.setBody(
        '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns="http://soap.sforce.com/2006/04/metadata">' +
          '<soapenv:Body><checkRetrieveStatusResponse><result><done>true</done><zipFile>' +
          base64Zip +
          '</zipFile></result></checkRetrieveStatusResponse></soapenv:Body></soapenv:Envelope>'
      );
      return res;
    }
  }

  private class DoneMockNoMatch implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      Compression.ZipWriter writer = new Compression.ZipWriter();
      writer.addEntry(
        'unpackaged/approvalProcesses/Account.Discount_Approval.approvalProcess',
        Blob.valueOf(
          '<?xml version="1.0" encoding="UTF-8"?><ApprovalProcess xmlns="http://soap.sforce.com/2006/04/metadata">' +
            '<approvalStep><assignedApprover><approver><type>queue</type><name>SomeQueue</name></approver></assignedApprover></approvalStep>' +
            '</ApprovalProcess>'
        )
      );
      String base64Zip = EncodingUtil.base64Encode(writer.getArchive());

      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      res.setBody(
        '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns="http://soap.sforce.com/2006/04/metadata">' +
          '<soapenv:Body><checkRetrieveStatusResponse><result><done>true</done><zipFile>' +
          base64Zip +
          '</zipFile></result></checkRetrieveStatusResponse></soapenv:Body></soapenv:Envelope>'
      );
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
  static void firstCallSubmitsAndReturnsContinuationState() {
    configureNamedCredential();
    Test.setMock(HttpCalloutMock.class, new SubmitMock());

    Test.startTest();
    ScanResult result = new ApprovalProcessScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(true, result.hasMoreChunks());
    System.assert(result.continuationToken.contains('09SFAKE0003'));
  }

  @isTest
  static void finalCallFindsMatchWhenDone() {
    configureNamedCredential();
    Id targetUserId = UserInfo.getUserId();
    String username = [SELECT Username FROM User WHERE Id = :targetUserId]
    .Username;
    Test.setMock(HttpCalloutMock.class, new DoneMockWithMatch(username));

    Test.startTest();
    ScanResult result = new ApprovalProcessScanner()
      .scan(targetUserId, '{"asyncId":"09SFAKE0003","attempts":1}');
    Test.stopTest();

    System.assertEquals(true, result.hasFindings());
    System.assertEquals(1, result.recordCount);
    System.assert(result.detailJson.contains('Discount_Approval'));
  }

  @isTest
  static void finalCallReturnsEmptyWhenApproverIsAQueueNotTheUser() {
    configureNamedCredential();
    Test.setMock(HttpCalloutMock.class, new DoneMockNoMatch());

    Test.startTest();
    ScanResult result = new ApprovalProcessScanner()
      .scan(UserInfo.getUserId(), '{"asyncId":"09SFAKE0003","attempts":1}');
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
  }

  @isTest
  static void givesUpAfterMaxPollAttempts() {
    configureNamedCredential();
    Integer originalMax = ApprovalProcessScanner.maxPollAttempts;
    ApprovalProcessScanner.maxPollAttempts = 2;

    Test.startTest();
    ScanResult result = new ApprovalProcessScanner()
      .scan(UserInfo.getUserId(), '{"asyncId":"09SFAKE0003","attempts":2}');
    Test.stopTest();

    ApprovalProcessScanner.maxPollAttempts = originalMax;

    System.assertEquals(true, result.isError);
  }

  @isTest
  static void scanReturnsErrorWithoutNamedCredentialConfigured() {
    Test.startTest();
    ScanResult result = new ApprovalProcessScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(true, result.isError);
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    ApprovalProcessScanner scanner = new ApprovalProcessScanner();
    System.assertEquals('Approval_Process_Approvers', scanner.getType());
    System.assertEquals('Metadata', scanner.getLayer());
    System.assertEquals(true, scanner.isBlocking());
    System.assertEquals(true, scanner.requiresCallout());
  }
}
