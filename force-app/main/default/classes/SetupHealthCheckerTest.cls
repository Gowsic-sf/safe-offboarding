@isTest
private class SetupHealthCheckerTest {

    private class SuccessMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody('{"size":1,"records":[{"Id":"01p000000000001"}]}');
            return res;
        }
    }

    private class FailStatusMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(401);
            res.setBody('{"error":"invalid_session_id"}');
            return res;
        }
    }

    private class ThrowingMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest req) {
            throw new CalloutException('Unable to complete the JWT token exchange.');
        }
    }

    @isTest
    static void allChecksReportNotConfiguredWithoutNamedCredential() {
        Test.startTest();
        List<SetupHealthChecker.HealthCheckResult> results = SetupHealthChecker.runAllChecks();
        Test.stopTest();

        System.assertEquals(3, results.size());
        System.assertEquals(SetupHealthChecker.STATUS_NOT_CONFIGURED, results[0].status);
        System.assertEquals(SetupHealthChecker.STATUS_NOT_CONFIGURED, results[2].status);
    }

    @isTest
    static void metadataScanToggleReportsWarningWhenOff() {
        Offboarding_Config__c config = new Offboarding_Config__c(
            SetupOwnerId = UserInfo.getOrganizationId(),
            Metadata_Scan_Enabled__c = false
        );
        insert config;

        Test.startTest();
        List<SetupHealthChecker.HealthCheckResult> results = SetupHealthChecker.runAllChecks();
        Test.stopTest();

        System.assertEquals(SetupHealthChecker.STATUS_WARNING, results[1].status);
    }

    @isTest
    static void metadataScanToggleReportsPassWhenOn() {
        Offboarding_Config__c config = new Offboarding_Config__c(
            SetupOwnerId = UserInfo.getOrganizationId(),
            Metadata_Scan_Enabled__c = true
        );
        insert config;

        Test.startTest();
        List<SetupHealthChecker.HealthCheckResult> results = SetupHealthChecker.runAllChecks();
        Test.stopTest();

        System.assertEquals(SetupHealthChecker.STATUS_PASS, results[1].status);
    }

    @isTest
    static void testCalloutPassesOnSuccessfulResponse() {
        Offboarding_Config__c config = new Offboarding_Config__c(
            SetupOwnerId = UserInfo.getOrganizationId(),
            Callout_Reference_Name__c = 'Safe_Offboarding_Named_Credential'
        );
        insert config;
        Test.setMock(HttpCalloutMock.class, new SuccessMock());

        Test.startTest();
        List<SetupHealthChecker.HealthCheckResult> results = SetupHealthChecker.runAllChecks();
        Test.stopTest();

        System.assertEquals(SetupHealthChecker.STATUS_PASS, results[0].status);
        System.assertEquals(SetupHealthChecker.STATUS_PASS, results[2].status);
    }

    @isTest
    static void testCalloutFailsOnErrorStatusCode() {
        Offboarding_Config__c config = new Offboarding_Config__c(
            SetupOwnerId = UserInfo.getOrganizationId(),
            Callout_Reference_Name__c = 'Safe_Offboarding_Named_Credential'
        );
        insert config;
        Test.setMock(HttpCalloutMock.class, new FailStatusMock());

        Test.startTest();
        List<SetupHealthChecker.HealthCheckResult> results = SetupHealthChecker.runAllChecks();
        Test.stopTest();

        System.assertEquals(SetupHealthChecker.STATUS_FAIL, results[2].status);
        System.assert(results[2].message.contains('401'));
        System.assertNotEquals(null, results[2].setupUrl);
    }

    @isTest
    static void testCalloutFailsOnException() {
        Offboarding_Config__c config = new Offboarding_Config__c(
            SetupOwnerId = UserInfo.getOrganizationId(),
            Callout_Reference_Name__c = 'Safe_Offboarding_Named_Credential'
        );
        insert config;
        Test.setMock(HttpCalloutMock.class, new ThrowingMock());

        Test.startTest();
        List<SetupHealthChecker.HealthCheckResult> results = SetupHealthChecker.runAllChecks();
        Test.stopTest();

        System.assertEquals(SetupHealthChecker.STATUS_FAIL, results[2].status);
        System.assert(results[2].message.contains('JWT token exchange'));
    }
}
