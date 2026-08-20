/**
 * Scanner #7 - Enterprise Territory Management 2 assignments. Territory
 * Management is edition-gated and UserTerritory2Association isn't a
 * compile-time type in every org's schema (confirmed absent from a Developer
 * Edition scratch org), so this is built as dynamic SOQL behind a
 * getGlobalDescribe() check rather than a static query.
 */
public with sharing class TerritoryAssignmentScanner implements IReferenceScanner {

    // Not final: tests swap this to a real, always-present object
    // (LoginHistory, which also has a UserId field) to exercise the
    // describe-found/query path, since UserTerritory2Association itself
    // doesn't exist in this dev sandbox (see class header).
    @TestVisible
    private static String OBJECT_API_NAME = 'UserTerritory2Association';

    public String getType() {
        return 'Territory_Assignment';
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

    // describe.getName() only ever resolves to OBJECT_API_NAME's own
    // hardcoded value via Schema.getGlobalDescribe() above - there is no
    // user-controllable object name here at all, and the only bound value
    // is userId. Suppressed because PMD flags the concatenation regardless.
    @SuppressWarnings('PMD.ApexSOQLInjection')
    public ScanResult scan(Id userId, String continuationToken) {
        Schema.SObjectType targetType = Schema.getGlobalDescribe().get(OBJECT_API_NAME);
        if (targetType == null) {
            return ScanResult.empty();
        }

        Schema.DescribeSObjectResult describe = targetType.getDescribe();
        if (!describe.isQueryable() || !describe.isAccessible()) {
            return ScanResult.empty();
        }

        try {
            String query = 'SELECT Id FROM ' + describe.getName() + ' WHERE UserId = :userId LIMIT 2000';
            List<SObject> assignments = Database.query(query, AccessLevel.USER_MODE);
            return buildResult(assignments);
        } catch (Exception ex) {
            return ScanResult.empty();
        }
    }

    // UserTerritory2Association only exists once Territory Management 2 is
    // enabled (a one-way org feature toggle, confirmed absent from this dev
    // sandbox) - the positive path can't be fixture-tested without flipping
    // that on. This takes the query result as a plain List<SObject> so the
    // sampling/count logic (the only real logic here) can be unit-tested
    // with any real Ids as a stand-in. Re-verify the query against a demo
    // org with Territory Management enabled before submission.
    @TestVisible
    private ScanResult buildResult(List<SObject> records) {
        if (records.isEmpty()) {
            return ScanResult.empty();
        }
        List<Id> sampleIds = new List<Id>();
        for (SObject record : records) {
            if (sampleIds.size() >= 20) {
                break;
            }
            sampleIds.add(record.Id);
        }
        return ScanResult.of(records.size(), sampleIds, null);
    }
}
