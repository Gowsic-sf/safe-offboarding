@isTest
private class ToolingApiClientTest {

    private class PagedMock implements HttpCalloutMock {
        public Integer callCount = 0;
        public HttpResponse respond(HttpRequest req) {
            callCount++;
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            if (req.getEndpoint().contains('nextpage')) {
                res.setBody('{"records":[{"Id":"2"}],"done":true,"nextRecordsUrl":null}');
            } else {
                res.setBody('{"records":[{"Id":"1"}],"done":false,"nextRecordsUrl":"/nextpage"}');
            }
            return res;
        }
    }

    private class ErrorMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(400);
            res.setBody('{"message":"malformed query"}');
            return res;
        }
    }

    private class ServerErrorThenSuccessMock implements HttpCalloutMock {
        public Integer callCount = 0;
        public HttpResponse respond(HttpRequest req) {
            callCount++;
            HttpResponse res = new HttpResponse();
            if (callCount < 2) {
                res.setStatusCode(500);
                res.setBody('Internal Server Error');
            } else {
                res.setStatusCode(200);
                res.setBody('{"records":[{"Id":"1"}],"done":true,"nextRecordsUrl":null}');
            }
            return res;
        }
    }

    private class AlwaysServerErrorMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(503);
            res.setBody('Service Unavailable');
            return res;
        }
    }

    @isTest
    static void queryFollowsPaginationUntilDone() {
        Test.setMock(HttpCalloutMock.class, new PagedMock());
        ToolingApiClient client = new ToolingApiClient('Some_Named_Credential');

        Test.startTest();
        List<Object> records = client.query('SELECT Id FROM Account', 100);
        Test.stopTest();

        System.assertEquals(2, records.size());
    }

    @isTest
    static void queryStopsAtMaxRecordsEvenIfMorePagesExist() {
        Test.setMock(HttpCalloutMock.class, new PagedMock());
        ToolingApiClient client = new ToolingApiClient('Some_Named_Credential');

        Test.startTest();
        List<Object> records = client.query('SELECT Id FROM Account', 1);
        Test.stopTest();

        System.assertEquals(1, records.size());
    }

    @isTest
    static void queryThrowsOnNonSuccessStatus() {
        Test.setMock(HttpCalloutMock.class, new ErrorMock());
        ToolingApiClient client = new ToolingApiClient('Some_Named_Credential');

        Boolean threw = false;
        Test.startTest();
        try {
            client.query('SELECT Id FROM Account', 100);
        } catch (ToolingApiClient.ToolingApiException ex) {
            threw = true;
            System.assert(ex.getMessage().contains('400'));
        }
        Test.stopTest();

        System.assertEquals(true, threw);
    }

    @isTest
    static void serverErrorIsRetriedAndSucceeds() {
        ServerErrorThenSuccessMock mock = new ServerErrorThenSuccessMock();
        Test.setMock(HttpCalloutMock.class, mock);
        ToolingApiClient client = new ToolingApiClient('Some_Named_Credential');

        Test.startTest();
        List<Object> records = client.query('SELECT Id FROM Account', 100);
        Test.stopTest();

        System.assertEquals(1, records.size());
        System.assertEquals(2, mock.callCount);
    }

    @isTest
    static void persistentServerErrorEventuallyThrows() {
        Test.setMock(HttpCalloutMock.class, new AlwaysServerErrorMock());
        ToolingApiClient client = new ToolingApiClient('Some_Named_Credential');

        Boolean threw = false;
        Test.startTest();
        try {
            client.query('SELECT Id FROM Account', 100);
        } catch (ToolingApiClient.ToolingApiException ex) {
            threw = true;
            System.assert(ex.getMessage().contains('503'));
        }
        Test.stopTest();

        System.assertEquals(true, threw);
    }
}
