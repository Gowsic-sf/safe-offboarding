/**
 * The actual "block deactivation until clean" enforcement the whole package
 * exists to provide. Two entry points: blockDeactivationIfNecessary() runs
 * from the User trigger and vetoes IsActive true->false transitions while a
 * request is still blocked; refreshBlockedState() recomputes that blocked
 * state from the current, live count of open blocking findings and is
 * called after every remediation batch run so the block clears the moment
 * the last blocking finding is resolved or ignored - never left stale.
 */
public with sharing class UserDeactivationGuard {

    public static void blockDeactivationIfNecessary(List<User> newUsers, Map<Id, User> oldUserMap) {
        Set<Id> deactivatingUserIds = new Set<Id>();
        for (User newUser : newUsers) {
            User oldUser = oldUserMap.get(newUser.Id);
            if (oldUser.IsActive && !newUser.IsActive) {
                deactivatingUserIds.add(newUser.Id);
            }
        }
        if (deactivatingUserIds.isEmpty()) {
            return;
        }

        Map<Id, Offboarding_Request__c> blockingRequestByUser = new Map<Id, Offboarding_Request__c>();
        for (Offboarding_Request__c req : [
            SELECT Id, User__c, Blocking_Findings__c
            FROM Offboarding_Request__c
            WHERE User__c IN :deactivatingUserIds
            AND Deactivation_Blocked__c = true
            AND Status__c != 'Complete'
            WITH USER_MODE
        ]) {
            blockingRequestByUser.put(req.User__c, req);
        }
        if (blockingRequestByUser.isEmpty()) {
            return;
        }

        for (User newUser : newUsers) {
            Offboarding_Request__c blockingRequest = blockingRequestByUser.get(newUser.Id);
            if (blockingRequest != null) {
                newUser.addError(
                    'Safe Offboarding: this user cannot be deactivated yet - ' +
                    blockingRequest.Blocking_Findings__c + ' blocking finding(s) are still unresolved. ' +
                    'Resolve or ignore them in the Safe Offboarding console first.'
                );
            }
        }
    }

    public static void refreshBlockedState(Set<Id> requestIds) {
        if (requestIds == null || requestIds.isEmpty()) {
            return;
        }

        Map<Id, Integer> blockingCountByRequest = new Map<Id, Integer>();
        for (AggregateResult ar : [
            SELECT Offboarding_Request__c req, COUNT(Id) findingCount
            FROM Offboarding_Finding__c
            WHERE Offboarding_Request__c IN :requestIds
            AND Status__c = 'Open'
            AND Is_Blocking__c = true
            WITH USER_MODE
            GROUP BY Offboarding_Request__c
        ]) {
            blockingCountByRequest.put((Id) ar.get('req'), (Integer) ar.get('findingCount'));
        }

        List<Offboarding_Request__c> updates = new List<Offboarding_Request__c>();
        for (Id requestId : requestIds) {
            Integer blockingCount = blockingCountByRequest.containsKey(requestId)
                ? blockingCountByRequest.get(requestId)
                : 0;
            updates.add(new Offboarding_Request__c(
                Id = requestId,
                Blocking_Findings__c = blockingCount,
                Deactivation_Blocked__c = blockingCount > 0
            ));
        }

        if (Schema.sObjectType.Offboarding_Request__c.isUpdateable()) {
            Database.update(updates, false, AccessLevel.USER_MODE);
        }
    }
}
