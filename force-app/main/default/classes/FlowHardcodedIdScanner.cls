/**
 * Scanner #17 - hardcoded references to the departing user's Id inside
 * active Flow definitions. Checks for both the 15- and 18-character forms
 * of the user's Id as a plain substring of the Flow's serialized metadata,
 * rather than a generic "any 005-prefixed string" regex - this is more
 * precise (no false positives from other users' Ids) and avoids compiling
 * a regex per Flow.
 *
 * Confirmed live against a real org: Tooling API rejects any query for the
 * Metadata field that could return more than one row
 * ("the query qualifications must specify no more than one row for
 * retrieval" - MALFORMED_QUERY). So this can't bulk-fetch every active
 * Flow's Metadata in one call the way the plan's own text suggests - it
 * fetches the candidate list cheaply (no Metadata field, one callout), then
 * one callout per Flow scoped to exactly that Id. That makes this
 * structurally identical to the describe-driven scanners: chunked across
 * transactions via ScanResult.continuationToken once a mature org has more
 * active Flows than fit under the 100-callout-per-transaction ceiling.
 *
 * Blocking: a Flow referencing this user by Id breaks silently once the
 * user is deactivated.
 */
public with sharing class FlowHardcodedIdScanner implements IReferenceScanner {
  @TestVisible
  private static Integer maxRecordsPerInvocation = 90;

  public String getType() {
    return 'Flow_Hardcoded_Ids';
  }

  public String getLayer() {
    return 'Metadata';
  }

  public Boolean isBlocking() {
    return true;
  }

  public Boolean requiresCallout() {
    return true;
  }

  public ScanResult scan(Id userId, String continuationToken) {
    String namedCredentialName = getNamedCredentialName();
    if (String.isBlank(namedCredentialName)) {
      return ScanResult.error('Named Credential is not configured.');
    }

    try {
      ToolingApiClient client = new ToolingApiClient(namedCredentialName);
      List<Object> candidates = client.query(
        'SELECT Id, MasterLabel FROM Flow WHERE Status = \'Active\'',
        2000
      );

      Integer startOffset = String.isBlank(continuationToken)
        ? 0
        : Integer.valueOf(continuationToken);
      Integer endExclusive = Math.min(
        startOffset + maxRecordsPerInvocation,
        candidates.size()
      );

      String userId18 = String.valueOf(userId);
      String userId15 = userId18.substring(0, 15);
      List<String> matchingFlowLabels = new List<String>();

      for (Integer i = startOffset; i < endExclusive; i++) {
        Map<String, Object> candidate = (Map<String, Object>) candidates[i];
        // flowId always comes from Salesforce's own Tooling API response,
        // never user input - used only as a query string value here, so no
        // Id.valueOf() coercion needed.
        String flowId = String.valueOf(candidate.get('Id'));
        String masterLabel = String.valueOf(candidate.get('MasterLabel'));

        List<Object> detailRows = client.query(
          'SELECT Id, Metadata FROM Flow WHERE Id = \'' + flowId + '\'',
          1
        );
        if (detailRows.isEmpty()) {
          continue;
        }
        Map<String, Object> detail = (Map<String, Object>) detailRows[0];
        Object metadata = detail.get('Metadata');
        if (metadata == null) {
          continue;
        }
        String serialized = JSON.serialize(metadata);
        if (serialized.contains(userId18) || serialized.contains(userId15)) {
          matchingFlowLabels.add(masterLabel);
        }
      }

      String nextToken = (endExclusive < candidates.size())
        ? String.valueOf(endExclusive)
        : null;

      if (matchingFlowLabels.isEmpty() && nextToken == null) {
        return ScanResult.empty();
      }
      return ScanResult.of(
        matchingFlowLabels.size(),
        new List<Id>(),
        JSON.serialize(matchingFlowLabels),
        nextToken
      );
    } catch (Exception ex) {
      return ScanResult.error(ex.getMessage());
    }
  }

  private String getNamedCredentialName() {
    Offboarding_Config__c config = Offboarding_Config__c.getOrgDefaults();
    return config.Callout_Reference_Name__c;
  }
}
