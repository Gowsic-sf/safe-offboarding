/**
 * Scanner #4 - manual (user-granted) sharing records. Describe-driven like
 * OwnershipScanner: detects each object's companion Share object by the
 * platform's own naming convention (ObjectShare for standard objects,
 * Object__Share for custom objects) rather than a hardcoded list, so newly
 * installed packages' custom objects are covered automatically.
 *
 * Same governor-limit fix as OwnershipScanner: one COUNT() per Share object
 * means a large org's Share-object count could exceed the
 * 100-SOQL-per-transaction limit within a single scan() call. Chunked across
 * transactions via ScanResult.continuationToken the same way.
 */
public with sharing class ManualShareScanner implements IReferenceScanner {
  @TestVisible
  private static Integer maxObjectsPerInvocation = 90;

  public String getType() {
    return 'Manual_Shares';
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
    Integer startOffset = String.isBlank(continuationToken)
      ? 0
      : Integer.valueOf(continuationToken);
    List<String> candidates = getShareObjectNames();
    candidates.sort();

    Integer endExclusive = Math.min(
      startOffset + maxObjectsPerInvocation,
      candidates.size()
    );
    Map<String, Integer> countsByObject = new Map<String, Integer>();
    Integer total = 0;

    for (Integer i = startOffset; i < endExclusive; i++) {
      String shareObjectName = candidates[i];
      Integer count = countManualShares(shareObjectName, userId);
      if (count > 0) {
        countsByObject.put(shareObjectName, count);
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
  private List<String> getShareObjectNames() {
    List<String> results = new List<String>();
    Map<String, Schema.SObjectType> globalDescribe = Schema.getGlobalDescribe();
    for (String key : globalDescribe.keySet()) {
      Schema.DescribeSObjectResult objectDescribe = globalDescribe.get(key)
        .getDescribe();
      if (!objectDescribe.isQueryable()) {
        continue;
      }
      String apiName = objectDescribe.getName();
      if (!apiName.endsWithIgnoreCase('Share')) {
        continue;
      }
      Map<String, Schema.SObjectField> fields = objectDescribe.fields.getMap();
      if (
        fields.containsKey('userorgroupid') && fields.containsKey('rowcause')
      ) {
        results.add(apiName);
      }
    }
    return results;
  }

  // shareObjectName is validated against Schema.getGlobalDescribe() just
  // above, never from user input; only the bound value is userId - safe
  // by construction. Suppressed because PMD can't see across that check.
  @SuppressWarnings('PMD.ApexSOQLInjection')
  @TestVisible
  private Integer countManualShares(String shareObjectName, Id userId) {
    try {
      Schema.SObjectType targetType = Schema.getGlobalDescribe()
        .get(shareObjectName);
      if (targetType == null) {
        return 0;
      }
      String safeObjectName = targetType.getDescribe().getName();
      String query =
        'SELECT COUNT() FROM ' +
        safeObjectName +
        ' WHERE UserOrGroupId = :userId AND RowCause = \'Manual\'';
      return Database.countQuery(query, AccessLevel.USER_MODE);
    } catch (Exception ex) {
      return 0;
    }
  }
}
