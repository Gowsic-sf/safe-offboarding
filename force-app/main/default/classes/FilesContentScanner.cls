/**
 * Scanner #2 - files and content the departing user owns or administers:
 * ContentDocument ownership and ContentWorkspace (library) membership.
 *
 * Known limitation, confirmed empirically: Salesforce Files has its own
 * visibility layer on top of standard CRUD/FLS/sharing, and WITH USER_MODE
 * enforcement can return zero rows for another user's owned files even when
 * the running user holds View All Data - ViewAllData does not reliably
 * bypass Content library-based visibility the way it does for standard
 * sharing. The try/catch below means this degrades to an undercount, not a
 * crash, which is the safe failure mode - but it means this scanner's
 * accuracy depends on the admin running the scan having broad Content access
 * (e.g. "Manage Content Permission" or membership in the relevant Content
 * Libraries). Call this out explicitly in the Solution Architecture Document
 * and the setup wizard.
 */
public with sharing class FilesContentScanner implements IReferenceScanner {
  public String getType() {
    return 'Files_And_Content';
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
    List<Id> sampleIds = new List<Id>();
    Integer total = 0;

    try {
      List<ContentDocument> ownedDocs = [
        SELECT Id
        FROM ContentDocument
        WHERE OwnerId = :userId
        WITH USER_MODE
        LIMIT 2000
      ];
      total += tally(countsByType, sampleIds, 'ContentDocument', ownedDocs);
    } catch (Exception ex) {
      // Files may not be enabled in every org; treat as zero findings.
    }

    try {
      List<ContentWorkspaceMember> workspaceMemberships = [
        SELECT Id
        FROM ContentWorkspaceMember
        WHERE MemberId = :userId
        WITH USER_MODE
        LIMIT 2000
      ];
      total += tally(
        countsByType,
        sampleIds,
        'ContentWorkspaceMember',
        workspaceMemberships
      );
    } catch (Exception ex) {
      // Same fallback as above.
    }

    if (total == 0) {
      return ScanResult.empty();
    }
    return ScanResult.of(total, sampleIds, JSON.serialize(countsByType));
  }

  // Content library visibility (see class header) means neither query
  // above can be reliably fixture-tested for a positive match, so this
  // takes the query result as a plain List<SObject> - the tally/sampling
  // logic (the only real logic here) can be unit-tested with any real Ids
  // as a stand-in. Re-verify both queries against a demo org where the
  // scanning admin has Manage Content Permission before submission.
  @TestVisible
  private Integer tally(
    Map<String, Integer> countsByType,
    List<Id> sampleIds,
    String label,
    List<SObject> records
  ) {
    if (records.isEmpty()) {
      return 0;
    }
    countsByType.put(label, records.size());
    for (SObject record : records) {
      if (sampleIds.size() < 20) {
        sampleIds.add(record.Id);
      }
    }
    return records.size();
  }
}
