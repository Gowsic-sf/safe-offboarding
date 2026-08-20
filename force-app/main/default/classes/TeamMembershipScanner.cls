/**
 * Scanner #3 - Account, Opportunity and Case team membership. Account Teams
 * and Opportunity Teams are edition-gated features whose sObject types don't
 * exist in every org's schema (confirmed: absent from a Developer Edition
 * scratch org). Referencing them as static SOQL would fail to *compile* in
 * any org lacking the feature - not just return zero rows - so this scanner
 * builds every query dynamically and checks getGlobalDescribe() first.
 */
public with sharing class TeamMembershipScanner implements IReferenceScanner {

    public String getType() {
        return 'Team_Membership';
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
        Map<String, Integer> countsByType = new Map<String, Integer>();
        Integer total = 0;

        total += countIfObjectExists('AccountTeamMember', 'UserId', userId, countsByType);
        total += countIfObjectExists('OpportunityTeamMember', 'UserId', userId, countsByType);
        total += countIfObjectExists('CaseTeamMember', 'MemberId', userId, countsByType);

        if (total == 0) {
            return ScanResult.empty();
        }
        return ScanResult.of(total, new List<Id>(), JSON.serialize(countsByType));
    }

    // objectApiName is validated against Schema.getGlobalDescribe() below;
    // userFieldName is always one of two hardcoded literals from scan()
    // above, never user input; the only bound value is userId - safe by
    // construction. Suppressed because PMD can't see across that check.
    @SuppressWarnings('PMD.ApexSOQLInjection')
    private Integer countIfObjectExists(
        String objectApiName, String userFieldName, Id userId, Map<String, Integer> countsByType
    ) {
        Schema.SObjectType targetType = Schema.getGlobalDescribe().get(objectApiName);
        if (targetType == null) {
            return 0;
        }
        Schema.DescribeSObjectResult describe = targetType.getDescribe();
        if (!describe.isQueryable() || !describe.isAccessible()) {
            return 0;
        }

        try {
            String safeObjectName = describe.getName();
            String query = 'SELECT COUNT() FROM ' + safeObjectName + ' WHERE ' + userFieldName + ' = :userId';
            Integer count = Database.countQuery(query, AccessLevel.USER_MODE);
            if (count > 0) {
                countsByType.put(safeObjectName, count);
            }
            return count;
        } catch (Exception ex) {
            return 0;
        }
    }
}
