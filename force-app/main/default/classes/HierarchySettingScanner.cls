/**
 * Scanner #14 - Hierarchy custom settings with a user-level override for the
 * departing user. Describe-driven: a Hierarchy custom setting is detected by
 * isCustomSetting() plus the presence of a SetupOwnerId field (List custom
 * settings don't have one). Blocking: a vanishing user-level override
 * silently changes behavior for whatever the setting configures.
 *
 * Chunked the same way as OwnershipScanner/ManualShareScanner, defensively -
 * hierarchy settings are typically far fewer than OwnerId-bearing objects,
 * but the same 100-SOQL-per-transaction ceiling still applies if an org has
 * a lot of them.
 */
public with sharing class HierarchySettingScanner implements IReferenceScanner {
  @TestVisible
  private static Integer maxObjectsPerInvocation = 90;

  public String getType() {
    return 'Hierarchy_Custom_Settings';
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

  public ScanResult scan(Id userId, String continuationToken) {
    Integer startOffset = String.isBlank(continuationToken)
      ? 0
      : Integer.valueOf(continuationToken);
    List<String> candidates = getHierarchyCustomSettingNames();
    candidates.sort();

    Integer endExclusive = Math.min(
      startOffset + maxObjectsPerInvocation,
      candidates.size()
    );
    Map<String, Integer> countsByObject = new Map<String, Integer>();
    Integer total = 0;

    for (Integer i = startOffset; i < endExclusive; i++) {
      String objectApiName = candidates[i];
      Integer count = countSetupOwnerRows(objectApiName, userId);
      if (count > 0) {
        countsByObject.put(objectApiName, count);
        total += count;
      }
    }

    String nextToken = (endExclusive < candidates.size())
      ? String.valueOf(endExclusive)
      : null;

    if (total == 0 && nextToken == null) {
      return ScanResult.empty();
    }
    return ScanResult.of(
      total,
      new List<Id>(),
      JSON.serialize(countsByObject),
      nextToken
    );
  }

  @TestVisible
  private List<String> getHierarchyCustomSettingNames() {
    List<String> results = new List<String>();
    Map<String, Schema.SObjectType> globalDescribe = Schema.getGlobalDescribe();
    for (String key : globalDescribe.keySet()) {
      Schema.DescribeSObjectResult objectDescribe = globalDescribe.get(key)
        .getDescribe();
      if (
        !objectDescribe.isCustomSetting() ||
        !objectDescribe.isQueryable() ||
        !objectDescribe.isAccessible()
      ) {
        continue;
      }
      if (objectDescribe.fields.getMap().containsKey('setupownerid')) {
        results.add(objectDescribe.getName());
      }
    }
    return results;
  }

  // objectApiName is validated against Schema.getGlobalDescribe() below,
  // never from user input; the only bound value is userId - safe by
  // construction. Suppressed because PMD can't see across that check.
  @SuppressWarnings('PMD.ApexSOQLInjection')
  private Integer countSetupOwnerRows(String objectApiName, Id userId) {
    try {
      Schema.SObjectType targetType = Schema.getGlobalDescribe()
        .get(objectApiName);
      if (targetType == null) {
        return 0;
      }
      String safeObjectName = targetType.getDescribe().getName();
      String query =
        'SELECT COUNT() FROM ' +
        safeObjectName +
        ' WHERE SetupOwnerId = :userId';
      return Database.countQuery(query, AccessLevel.USER_MODE);
    } catch (Exception ex) {
      return 0;
    }
  }
}
