/**
 * Scanner #16 - Omni-Channel / Field Service resources tied to the departing
 * user. ServiceResource is a Field Service Lightning object that, like
 * AccountTeamMember/OpportunityTeamMember/UserTerritory2Association before
 * it, isn't guaranteed to exist as a compile-time type in every edition -
 * built as dynamic SOQL behind a getGlobalDescribe() check from the start
 * this time, rather than discovering the compile failure the hard way.
 */
public with sharing class OmniChannelFieldServiceScanner implements IReferenceScanner {

    // Not final: a test swaps this to a real, always-present object
    // (FeedItem, which has a RelatedRecordId field) to exercise the
    // describe-found/query path, since ServiceResource itself doesn't exist
    // without Field Service enabled (see class header).
    @TestVisible
    private static String OBJECT_API_NAME = 'ServiceResource';

    public String getType() {
        return 'Omni_Channel_Field_Service';
    }

    public String getLayer() {
        return 'Config';
    }

    public Boolean isBlocking() {
        return true;
    }

    public Boolean requiresCallout() {
        return false;
    }

    // describe.getName() only ever resolves to OBJECT_API_NAME's own
    // hardcoded value via Schema.getGlobalDescribe() below - there is no
    // user-controllable object name here, and the only bound value is
    // userId. Suppressed because PMD flags the concatenation regardless.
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
            String query = 'SELECT Id FROM ' + describe.getName() +
                ' WHERE RelatedRecordId = :userId AND IsActive = true LIMIT 2000';
            List<SObject> resources = Database.query(query, AccessLevel.USER_MODE);
            return buildResult(resources);
        } catch (Exception ex) {
            return ScanResult.empty();
        }
    }

    // ServiceResource only exists once Field Service is enabled (confirmed
    // absent from this dev sandbox) - the positive path can't be
    // fixture-tested without that add-on feature. This takes the query
    // result as a plain List<SObject> so the sampling/count logic (the only
    // real logic here) can be unit-tested with any real Ids as a stand-in.
    // Re-verify the query against a demo org with Field Service enabled
    // before submission.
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
