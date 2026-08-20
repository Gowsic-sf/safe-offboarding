/**
 * Scanner #1 - record ownership. Describe-driven: iterates every queryable
 * sObject with an OwnerId field and runs a COUNT() against it. Object names
 * come only from Schema.getGlobalDescribe() keys, never from user input, so
 * there is no dynamic-SOQL injection surface here even though the query text
 * itself is built dynamically.
 *
 * Governor limit note, confirmed twice now - once via Step 0 spike 2 (156
 * candidates in a scratch org), and again live in a real sandbox (172
 * candidates, with Offboarding_Request__c itself sorting to index 101 - past
 * a 90-object cap, which silently dropped a real, guaranteed finding in a
 * test). One COUNT() per object will exceed the 100-SOQL-per-transaction
 * limit well within a mature org (plan estimate: 400-900 candidates). Fixed
 * with real cross-transaction chunking via ScanResult.continuationToken (a
 * String-encoded integer offset for this scanner): each invocation
 * processes maxObjectsPerInvocation objects starting there and tells the
 * caller where to resume if there's more.
 */
public with sharing class OwnershipScanner implements IReferenceScanner {

    @TestVisible
    private static Integer maxObjectsPerInvocation = 90;

    // Test-only override for the describe-driven candidate list below - lets
    // a test pin down a small, deterministic candidate set instead of
    // depending on however many queryable-with-OwnerId objects this
    // specific org happens to have today. Confirmed live, twice: this
    // org's real count has already drifted Offboarding_Request__c's
    // alphabetical position from 101 to exactly 100 between two points in
    // the same project - a test sized to "just barely include the real
    // target index" breaks again every time an unrelated package/metadata
    // change adds one more candidate object ahead of it. Null (the
    // default) means "use the real org describe", unchanged for every
    // caller that doesn't set this.
    @TestVisible
    private static List<String> candidatesOverrideForTests;

    public String getType() {
        return 'Record_Ownership';
    }

    public String getLayer() {
        return 'Data';
    }

    public Boolean isBlocking() {
        return false;
    }

    public Boolean requiresCallout() {
        return false;
    }

    public ScanResult scan(Id userId, String continuationToken) {
        Integer startOffset = String.isBlank(continuationToken) ? 0 : Integer.valueOf(continuationToken);
        List<String> candidates = getQueryableObjectsWithOwner();
        candidates.sort();

        Integer endExclusive = Math.min(startOffset + maxObjectsPerInvocation, candidates.size());
        Map<String, Integer> countsByObject = new Map<String, Integer>();
        Integer totalRecords = 0;

        for (Integer i = startOffset; i < endExclusive; i++) {
            String objectApiName = candidates[i];
            Integer count = countOwnedRecords(objectApiName, userId);
            if (count > 0) {
                countsByObject.put(objectApiName, count);
                totalRecords += count;
            }
        }

        String nextToken = (endExclusive < candidates.size()) ? String.valueOf(endExclusive) : null;

        if (totalRecords == 0 && nextToken == null) {
            return ScanResult.empty();
        }
        return ScanResult.of(totalRecords, new List<Id>(), JSON.serialize(countsByObject), nextToken);
    }

    @TestVisible
    private List<String> getQueryableObjectsWithOwner() {
        if (candidatesOverrideForTests != null) {
            return new List<String>(candidatesOverrideForTests);
        }
        List<String> results = new List<String>();
        Map<String, Schema.SObjectType> globalDescribe = Schema.getGlobalDescribe();
        for (String key : globalDescribe.keySet()) {
            Schema.DescribeSObjectResult objectDescribe = globalDescribe.get(key).getDescribe();
            if (!objectDescribe.isQueryable() || !objectDescribe.isAccessible()) {
                continue;
            }
            Map<String, Schema.SObjectField> fields = objectDescribe.fields.getMap();
            if (fields.containsKey('ownerid')) {
                results.add(objectDescribe.getName());
            }
        }
        return results;
    }

    // The object name is validated against Schema.getGlobalDescribe() by
    // validateAgainstDescribe() below, never taken from user input, and the
    // only bound value is the userId parameter - safe by construction, but
    // PMD's SOQL-injection rule can't see across that describe-based
    // whitelist check, hence the suppression.
    @SuppressWarnings('PMD.ApexSOQLInjection')
    private Integer countOwnedRecords(String objectApiName, Id userId) {
        try {
            String safeObjectName = validateAgainstDescribe(objectApiName);
            if (safeObjectName == null) {
                return 0;
            }
            String query = 'SELECT COUNT() FROM ' + safeObjectName + ' WHERE OwnerId = :userId';
            return Database.countQuery(query, AccessLevel.USER_MODE);
        } catch (Exception ex) {
            // Some objects reject filtering or counting on OwnerId (e.g. certain
            // setup objects) - skip rather than let one object abort the scan.
            return 0;
        }
    }

    private String validateAgainstDescribe(String objectApiName) {
        Schema.SObjectType targetType = Schema.getGlobalDescribe().get(objectApiName);
        if (targetType == null) {
            return null;
        }
        return targetType.getDescribe().getName();
    }
}
