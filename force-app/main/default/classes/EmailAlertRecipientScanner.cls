/**
 * Scanner #19 - email alerts (workflow alerts) that name the departing user
 * as an explicit recipient. Confirmed empirically (this session, against a
 * real org with real alerts) that Tooling API's WorkflowAlert.Metadata field
 * DOES return the full recipients array including specific user Ids -
 * contrary to the plan's own note that this was unverified and might need
 * routing through the slower Metadata API retrieve() path. It doesn't.
 *
 * Also confirmed live: Tooling API rejects bulk-querying the Metadata field
 * ("the query qualifications must specify no more than one row for
 * retrieval" - MALFORMED_QUERY, same restriction hit and fixed in
 * FlowHardcodedIdScanner). So this fetches the alert Id/DeveloperName list
 * cheaply first, then one callout per alert scoped to exactly that Id, and
 * is chunked across transactions via ScanResult.continuationToken the same
 * way.
 *
 * Blocking: an alert that silently stops reaching anyone is exactly the
 * kind of breakage this product exists to catch.
 */
public with sharing class EmailAlertRecipientScanner implements IReferenceScanner {
  @TestVisible
  private static Integer maxRecordsPerInvocation = 90;

  public String getType() {
    return 'Email_Alert_Recipients';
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
        'SELECT Id, DeveloperName FROM WorkflowAlert',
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
      List<String> matchingAlertNames = new List<String>();

      for (Integer i = startOffset; i < endExclusive; i++) {
        Map<String, Object> candidate = (Map<String, Object>) candidates[i];
        // alertId always comes from Salesforce's own Tooling API response,
        // never user input - used only as a query string value here, so no
        // Id.valueOf() coercion needed (and real record Ids don't need it
        // validated; they're trusted by construction).
        String alertId = String.valueOf(candidate.get('Id'));
        String developerName = String.valueOf(candidate.get('DeveloperName'));

        List<Object> detailRows = client.query(
          'SELECT Id, Metadata FROM WorkflowAlert WHERE Id = \'' +
            alertId +
            '\'',
          1
        );
        if (detailRows.isEmpty()) {
          continue;
        }
        Map<String, Object> detail = (Map<String, Object>) detailRows[0];
        Map<String, Object> metadata = (Map<String, Object>) detail.get(
          'Metadata'
        );
        if (
          metadata != null && namesUserAsRecipient(metadata, userId18, userId15)
        ) {
          matchingAlertNames.add(developerName);
        }
      }

      String nextToken = (endExclusive < candidates.size())
        ? String.valueOf(endExclusive)
        : null;

      if (matchingAlertNames.isEmpty() && nextToken == null) {
        return ScanResult.empty();
      }
      return ScanResult.of(
        matchingAlertNames.size(),
        new List<Id>(),
        JSON.serialize(matchingAlertNames),
        nextToken
      );
    } catch (Exception ex) {
      return ScanResult.error(ex.getMessage());
    }
  }

  private Boolean namesUserAsRecipient(
    Map<String, Object> metadata,
    String userId18,
    String userId15
  ) {
    Object recipientsObj = metadata.get('recipients');
    if (!(recipientsObj instanceof List<Object>)) {
      return false;
    }
    for (Object recipientObj : (List<Object>) recipientsObj) {
      Map<String, Object> recipient = (Map<String, Object>) recipientObj;
      String recipientType = String.valueOf(recipient.get('type'));
      String recipientValue = recipient.get('recipient') == null
        ? null
        : String.valueOf(recipient.get('recipient'));
      if (
        recipientType == 'user' &&
        recipientValue != null &&
        (recipientValue == userId18 ||
        recipientValue == userId15)
      ) {
        return true;
      }
    }
    return false;
  }

  private String getNamedCredentialName() {
    Offboarding_Config__c config = Offboarding_Config__c.getOrgDefaults();
    return config.Callout_Reference_Name__c;
  }
}
