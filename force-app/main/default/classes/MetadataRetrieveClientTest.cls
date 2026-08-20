@isTest
private class MetadataRetrieveClientTest {
  private class SubmitMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      res.setBody(
        '<?xml version="1.0" encoding="UTF-8"?>' +
          '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns="http://soap.sforce.com/2006/04/metadata">' +
          '<soapenv:Body><retrieveResponse><result><done>false</done><id>09SFAKE0001</id><state>Queued</state></result></retrieveResponse></soapenv:Body>' +
          '</soapenv:Envelope>'
      );
      return res;
    }
  }

  private class NotDoneMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      res.setBody(
        '<?xml version="1.0" encoding="UTF-8"?>' +
          '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns="http://soap.sforce.com/2006/04/metadata">' +
          '<soapenv:Body><checkRetrieveStatusResponse><result><done>false</done><state>InProgress</state></result></checkRetrieveStatusResponse></soapenv:Body>' +
          '</soapenv:Envelope>'
      );
      return res;
    }
  }

  private class DoneMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      Compression.ZipWriter writer = new Compression.ZipWriter();
      writer.addEntry(
        'unpackaged/assignmentRules/Lead.assignmentRules',
        Blob.valueOf('<AssignmentRules/>')
      );
      writer.addEntry('unpackaged/package.xml', Blob.valueOf('<Package/>'));
      String base64Zip = EncodingUtil.base64Encode(writer.getArchive());

      HttpResponse res = new HttpResponse();
      res.setStatusCode(200);
      res.setBody(
        '<?xml version="1.0" encoding="UTF-8"?>' +
          '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns="http://soap.sforce.com/2006/04/metadata">' +
          '<soapenv:Body><checkRetrieveStatusResponse><result><done>true</done><zipFile>' +
          base64Zip +
          '</zipFile></result></checkRetrieveStatusResponse></soapenv:Body>' +
          '</soapenv:Envelope>'
      );
      return res;
    }
  }

  private class ErrorMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(500);
      res.setBody(
        '<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns:sf="http://soap.sforce.com/2006/04/metadata">' +
          '<soapenv:Body><soapenv:Fault><faultcode>sf:INVALID_LOCATOR</faultcode><faultstring>Retrieve result has been deleted.</faultstring></soapenv:Fault></soapenv:Body>' +
          '</soapenv:Envelope>'
      );
      return res;
    }
  }

  @isTest
  static void submitRetrieveReturnsAsyncProcessId() {
    Test.setMock(HttpCalloutMock.class, new SubmitMock());
    MetadataRetrieveClient client = new MetadataRetrieveClient(
      'Safe_Offboarding_Named_Credential'
    );

    Test.startTest();
    String asyncId = client.submitRetrieve('AssignmentRules');
    Test.stopTest();

    System.assertEquals('09SFAKE0001', asyncId);
  }

  @isTest
  static void pollReturnsNullWhenNotDone() {
    Test.setMock(HttpCalloutMock.class, new NotDoneMock());
    MetadataRetrieveClient client = new MetadataRetrieveClient(
      'Safe_Offboarding_Named_Credential'
    );

    Test.startTest();
    Map<String, Blob> files = client.pollAndExtractIfDone('09SFAKE0001');
    Test.stopTest();

    System.assertEquals(null, files);
  }

  @isTest
  static void pollExtractsFilesWhenDoneAndSkipsPackageXml() {
    Test.setMock(HttpCalloutMock.class, new DoneMock());
    MetadataRetrieveClient client = new MetadataRetrieveClient(
      'Safe_Offboarding_Named_Credential'
    );

    Test.startTest();
    Map<String, Blob> files = client.pollAndExtractIfDone('09SFAKE0001');
    Test.stopTest();

    System.assertNotEquals(null, files);
    System.assertEquals(1, files.size());
    System.assert(
      files.containsKey('unpackaged/assignmentRules/Lead.assignmentRules')
    );
    System.assertEquals(
      '<AssignmentRules/>',
      files.get('unpackaged/assignmentRules/Lead.assignmentRules').toString()
    );
  }

  @isTest
  static void sendThrowsOnNonSuccessStatus() {
    Test.setMock(HttpCalloutMock.class, new ErrorMock());
    MetadataRetrieveClient client = new MetadataRetrieveClient(
      'Safe_Offboarding_Named_Credential'
    );

    Boolean threw = false;
    Test.startTest();
    try {
      client.submitRetrieve('AssignmentRules');
    } catch (MetadataRetrieveClient.MetadataRetrieveException ex) {
      threw = true;
      System.assert(ex.getMessage().contains('500'));
    }
    Test.stopTest();

    System.assertEquals(true, threw);
  }
}
