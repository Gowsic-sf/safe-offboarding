@isTest
private class AssignmentRuleScannerTest {
  private class SubmitMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      res.setBody(
        '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns="http://soap.sforce.com/2006/04/metadata">' +
        '<soapenv:Body><retrieveResponse><result><done>false</done><id>09SFAKE0001</id></result></retrieveResponse></soapenv:Body></soapenv:Envelope>'
      );
      return res;
    }
  }

  private class NotDoneMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      res.setBody(
        '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns="http://soap.sforce.com/2006/04/metadata">' +
        '<soapenv:Body><checkRetrieveStatusResponse><result><done>false</done></result></checkRetrieveStatusResponse></soapenv:Body></soapenv:Envelope>'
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
        'unpackaged/assignmentRules/Lead.assignmentRules',
        Blob.valueOf(
          '<?xml version="1.0" encoding="UTF-8"?><AssignmentRules xmlns="http://soap.sforce.com/2006/04/metadata">' +
            '<assignmentRule><ruleEntry><assignedTo>' +
            username +
            '</assignedTo><assignedToType>User</assignedToType></ruleEntry></assignmentRule>' +
            '</AssignmentRules>'
        )
      );
      writer.addEntry('unpackaged/package.xml', Blob.valueOf('<Package/>'));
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
        'unpackaged/assignmentRules/Lead.assignmentRules',
        Blob.valueOf(
          '<?xml version="1.0" encoding="UTF-8"?><AssignmentRules xmlns="http://soap.sforce.com/2006/04/metadata">' +
            '<assignmentRule><ruleEntry><assignedTo>someone.else@example.com</assignedTo><assignedToType>User</assignedToType></ruleEntry></assignmentRule>' +
            '</AssignmentRules>'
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
    ScanResult result = new AssignmentRuleScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(true, result.hasMoreChunks());
    System.assertEquals(false, result.hasFindings());
    System.assert(result.continuationToken.contains('09SFAKE0001'));
  }

  @isTest
  static void secondCallReturnsContinuingWhenNotYetDone() {
    configureNamedCredential();
    Test.setMock(HttpCalloutMock.class, new NotDoneMock());

    Test.startTest();
    ScanResult result = new AssignmentRuleScanner()
      .scan(UserInfo.getUserId(), '{"asyncId":"09SFAKE0001","attempts":0}');
    Test.stopTest();

    System.assertEquals(true, result.hasMoreChunks());
    System.assert(result.continuationToken.contains('"attempts":1'));
  }

  @isTest
  static void finalCallFindsMatchWhenDone() {
    configureNamedCredential();
    Id targetUserId = UserInfo.getUserId();
    String username = [SELECT Username FROM User WHERE Id = :targetUserId]
    .Username;
    Test.setMock(HttpCalloutMock.class, new DoneMockWithMatch(username));

    Test.startTest();
    ScanResult result = new AssignmentRuleScanner()
      .scan(targetUserId, '{"asyncId":"09SFAKE0001","attempts":1}');
    Test.stopTest();

    System.assertEquals(false, result.hasMoreChunks());
    System.assertEquals(true, result.hasFindings());
    System.assertEquals(1, result.recordCount);
    System.assert(result.detailJson.contains('Lead.assignmentRules'));
  }

  @isTest
  static void finalCallReturnsEmptyWhenNoMatch() {
    configureNamedCredential();
    Test.setMock(HttpCalloutMock.class, new DoneMockNoMatch());

    Test.startTest();
    ScanResult result = new AssignmentRuleScanner()
      .scan(UserInfo.getUserId(), '{"asyncId":"09SFAKE0001","attempts":1}');
    Test.stopTest();

    System.assertEquals(false, result.hasFindings());
    System.assertEquals(false, result.hasMoreChunks());
  }

  @isTest
  static void givesUpAfterMaxPollAttempts() {
    configureNamedCredential();
    Integer originalMax = AssignmentRuleScanner.maxPollAttempts;
    AssignmentRuleScanner.maxPollAttempts = 2;

    Test.startTest();
    ScanResult result = new AssignmentRuleScanner()
      .scan(UserInfo.getUserId(), '{"asyncId":"09SFAKE0001","attempts":2}');
    Test.stopTest();

    AssignmentRuleScanner.maxPollAttempts = originalMax;

    System.assertEquals(true, result.isError);
    System.assert(result.errorMessage.contains('Gave up'));
  }

  @isTest
  static void scanReturnsErrorWithoutNamedCredentialConfigured() {
    Test.startTest();
    ScanResult result = new AssignmentRuleScanner()
      .scan(UserInfo.getUserId(), null);
    Test.stopTest();

    System.assertEquals(true, result.isError);
  }

  @isTest
  static void scannerMetadataIsCorrect() {
    AssignmentRuleScanner scanner = new AssignmentRuleScanner();
    System.assertEquals('Assignment_Rules', scanner.getType());
    System.assertEquals('Metadata', scanner.getLayer());
    System.assertEquals(true, scanner.isBlocking());
    System.assertEquals(true, scanner.requiresCallout());
  }
}
