/**
 * Public entry point for starting an offboarding scan. The scan counts
 * records owned by someone else, which needs visibility beyond normal
 * sharing rules - so instead of a "without sharing" class, this class stays
 * "with sharing" and explicitly requires the running user to hold
 * ViewAllData, refusing to run otherwise. See the Solution Architecture
 * Document for the full rationale.
 */
public with sharing class OffboardingService {

    public class OffboardingServiceException extends Exception {}

    @AuraEnabled
    public static Id startScan(Id userId) {
        if (userId == null) {
            throw new OffboardingServiceException('A user must be selected before starting a scan.');
        }
        if (!hasViewAllData()) {
            throw new OffboardingServiceException(
                'Starting an offboarding scan requires the View All Data permission, ' +
                'because the scan must see records owned by other users.'
            );
        }
        if (!Schema.sObjectType.Offboarding_Request__c.isCreateable()) {
            throw new OffboardingServiceException('Insufficient access to create an Offboarding Request.');
        }
        if (hasActiveRequest(userId)) {
            throw new OffboardingServiceException(
                'A scan or remediation is already in progress for this user. ' +
                'Wait for it to finish, then start another.'
            );
        }

        Offboarding_Request__c request = new Offboarding_Request__c(
            User__c = userId,
            Requested_By__c = UserInfo.getUserId(),
            Status__c = 'Scanning',
            Scan_Started__c = System.now()
        );
        Database.insert(new List<Offboarding_Request__c>{ request }, AccessLevel.USER_MODE);

        OffboardingLogger.log(request.Id, 'Scan Started', 'Target user: ' + userId);

        List<Offboarding_Scanner__mdt> scannerConfigs = ScannerRegistry.getEnabledScannerConfigs();
        if (scannerConfigs.isEmpty()) {
            OffboardingLogger.log(request.Id, 'Scan Completed', 'No enabled scanners configured.');
            Database.update(new List<Offboarding_Request__c>{
                new Offboarding_Request__c(Id = request.Id, Status__c = 'Scanned', Scan_Completed__c = System.now())
            }, AccessLevel.USER_MODE);
        } else {
            System.enqueueJob(new OffboardingScanQueueable(request.Id, userId, scannerConfigs));
        }

        return request.Id;
    }

    /**
     * Guards against duplicate concurrent scans for the same user - a
     * double-click, a second browser tab, or a different admin all
     * triggering startScan() for the same departing user at once would
     * otherwise create two parallel Offboarding_Request__c records and two
     * independent OffboardingScanQueueable chains scanning the same data,
     * wasting governor limits and leaving the UI's "latest request" query
     * pointing at whichever one happens to finish or update last. Simpler
     * than a real queue (per the user's own guidance: if a queue is
     * difficult, just block the second attempt with a clear message) - the
     * admin retries once the active one finishes.
     */
    private static Boolean hasActiveRequest(Id userId) {
        return ![
            SELECT Id
            FROM Offboarding_Request__c
            WHERE User__c = :userId
            AND Status__c IN ('Scanning', 'Remediating')
            WITH USER_MODE
            LIMIT 1
        ].isEmpty();
    }

    /**
     * Checks whether the running user effectively holds View All Data, via
     * their Profile or any assigned Permission Set. Deliberately queries
     * Profile/PermissionSet without WITH USER_MODE: this is a self-permission
     * check, not access to subscriber business data, and gating it behind
     * the very permission it's checking for would be circular - documented
     * in the Solution Architecture Document as a reviewed exception.
     */
    @SuppressWarnings('PMD.ApexCRUDViolation')
    private static Boolean hasViewAllData() {
        Boolean profileGrantsIt = ![
            SELECT Id
            FROM Profile
            WHERE Id = :UserInfo.getProfileId()
            AND PermissionsViewAllData = true
        ].isEmpty();
        if (profileGrantsIt) {
            return true;
        }

        Boolean permissionSetGrantsIt = ![
            SELECT Id
            FROM PermissionSetAssignment
            WHERE AssigneeId = :UserInfo.getUserId()
            AND PermissionSet.PermissionsViewAllData = true
        ].isEmpty();
        return permissionSetGrantsIt;
    }
}
