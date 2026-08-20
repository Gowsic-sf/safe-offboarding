@isTest
private class OffboardingLoggerTest {

    @isTest
    static void logWritesAnEntryLinkedToTheRequest() {
        Offboarding_Request__c req = new Offboarding_Request__c(Status__c = 'Scanning');
        insert req;

        Test.startTest();
        OffboardingLogger.log(req.Id, 'Unit Test Event', 'some detail');
        Test.stopTest();

        List<Offboarding_Log__c> logs = [
            SELECT Event__c, Detail__c, Offboarding_Request__c
            FROM Offboarding_Log__c
            WHERE Offboarding_Request__c = :req.Id
        ];
        System.assertEquals(1, logs.size());
        System.assertEquals('Unit Test Event', logs[0].Event__c);
        System.assertEquals('some detail', logs[0].Detail__c);
    }

    @isTest
    static void logIsANoOpWithoutARequestIdOrEvent() {
        Test.startTest();
        OffboardingLogger.log(null, 'Event', 'detail');
        OffboardingLogger.log(UserInfo.getUserId(), '', 'detail');
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Offboarding_Log__c]);
    }
}
