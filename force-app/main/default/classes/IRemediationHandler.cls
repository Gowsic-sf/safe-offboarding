/**
 * One handler per Offboarding_Finding__c.Reference_Type__c that supports
 * automated remediation. Deliberately not every reference type has one - see
 * RemediationHandlerRegistry for which do and why the rest don't.
 */
public interface IRemediationHandler {
  RemediationOutcome remediate(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding
  );

  // Reverses a previously-successful remediate() call, using the
  // snapshotJson that call's RemediationOutcome captured (RemediationBatch
  // only ever calls this when a snapshot exists - see
  // Offboarding_Action__c.Revert_Snapshot__c). finding is passed
  // separately (not re-derived from action) since a handler may need the
  // departing user's current state (e.g. IsActive) to decide whether
  // reverting is even possible.
  RemediationOutcome revert(
    Offboarding_Action__c action,
    Offboarding_Finding__c finding,
    String snapshotJson
  );
}
