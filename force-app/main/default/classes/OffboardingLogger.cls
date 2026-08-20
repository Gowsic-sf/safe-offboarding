/**
 * Writes the Offboarding_Log__c audit trail. Called from everywhere in the
 * package; a logging failure must never break its caller, so every DML here
 * is wrapped and swallowed to a debug line rather than rethrown.
 */
public with sharing class OffboardingLogger {

    public static void log(Id requestId, String event, String detail) {
        if (requestId == null || String.isBlank(event)) {
            return;
        }
        try {
            Offboarding_Log__c entry = new Offboarding_Log__c(
                Offboarding_Request__c = requestId,
                Timestamp__c = System.now(),
                Actor__c = UserInfo.getUserId(),
                Event__c = event.abbreviate(80),
                Detail__c = String.isBlank(detail) ? null : detail.abbreviate(32000)
            );
            Database.insert(new List<Offboarding_Log__c>{ entry }, AccessLevel.USER_MODE);
        } catch (Exception ex) {
            System.debug(LoggingLevel.WARN, 'OffboardingLogger failed to write log entry: ' + ex.getMessage());
        }
    }
}
