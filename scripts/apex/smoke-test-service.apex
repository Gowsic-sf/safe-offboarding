Id runningUserId = UserInfo.getUserId();
Id requestId = OffboardingService.startScan(runningUserId);
System.debug('Created Offboarding_Request__c: ' + requestId);

Offboarding_Request__c req = [
    SELECT Id, Status__c, Total_Findings__c, Blocking_Findings__c, Scan_Started__c, Scan_Completed__c
    FROM Offboarding_Request__c
    WHERE Id = :requestId
];
System.debug('Request status: ' + req.Status__c + ', total findings: ' + req.Total_Findings__c);

List<Offboarding_Log__c> logs = [
    SELECT Event__c, Detail__c
    FROM Offboarding_Log__c
    WHERE Offboarding_Request__c = :requestId
    ORDER BY Timestamp__c ASC
];
for (Offboarding_Log__c logEntry : logs) {
    System.debug('LOG: ' + logEntry.Event__c + ' - ' + logEntry.Detail__c);
}
