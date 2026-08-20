/**
 * Maps a Finding's Reference_Type__c to the handler that knows how to
 * remediate it. Deliberately a fixed Apex map, not CMDT-driven like
 * ScannerRegistry: which findings are safe to auto-remediate is a product/
 * security decision made by this package's own code, not something a
 * subscriber admin should be able to reconfigure by editing a record.
 *
 * Only reference types with a well-understood, low-risk DML path are
 * registered here - not necessarily Reassign+Remove for every one of them;
 * several only support a single action their own handler enforces
 * (Direct_Reports/Delegated_Approver: Reassign only: Reports_Owned/
 * Team_Membership/Territory_Assignment/Hierarchy_Custom_Settings: Remove
 * only; Scheduled_Apex_Jobs: Abort only). Files_And_Content and Chatter
 * each cover multiple object types with genuinely different actions per
 * type (real ownership vs. a membership/follow row), scoped via
 * Target_Object_Type__c the same way Record_Ownership already is.
 *
 * Reference types absent from this map (Approval_Process_Approvers,
 * Assignment_Rules, Escalation_Rules, Dashboard_Running_User,
 * Pending_Approvals, Omni_Channel_Field_Service) have no automated handler
 * on purpose - either because remediating them safely means editing the
 * subscriber's own ApprovalProcess/AssignmentRule/EscalationRule/Dashboard
 * metadata (which this package must never do unattended - see the
 * hardcoded-Id scanners' "flag, don't touch" design), or because no safe,
 * verified plain-DML reassignment path exists for them (a scheduled job has
 * no "resubmit as someone else" operation to abort into; a pending approval
 * work item's reassignment isn't a supported field update; Omni-Channel's
 * objects are complex and licensing-aware enough that "DML path hasn't been
 * verified" stays the honest state). RemediationService degrades those to
 * "Ignore only" with a clear reason shown in the UI, never a silent no-op.
 */
public with sharing class RemediationHandlerRegistry {

    private static final Map<String, Type> HANDLERS_BY_REFERENCE_TYPE = new Map<String, Type>{
        'Record_Ownership' => OwnershipRemediationHandler.class,
        'Manual_Shares' => ManualShareRemediationHandler.class,
        'Queue_Membership' => QueueMembershipRemediationHandler.class,
        'Public_Group_Membership' => PublicGroupRemediationHandler.class,
        'Direct_Reports' => DirectReportsRemediationHandler.class,
        'Delegated_Approver' => DelegatedApproverRemediationHandler.class,
        'Reports_Owned' => ReportsOwnedRemediationHandler.class,
        'Team_Membership' => TeamMembershipRemediationHandler.class,
        'Territory_Assignment' => TerritoryRemediationHandler.class,
        'Hierarchy_Custom_Settings' => HierarchySettingRemediationHandler.class,
        'Scheduled_Apex_Jobs' => ScheduledJobRemediationHandler.class,
        'Files_And_Content' => FilesContentRemediationHandler.class,
        'Chatter' => ChatterRemediationHandler.class
    };

    public static Boolean hasHandler(String referenceType) {
        return HANDLERS_BY_REFERENCE_TYPE.containsKey(referenceType);
    }

    public static IRemediationHandler getHandler(String referenceType) {
        Type handlerType = HANDLERS_BY_REFERENCE_TYPE.get(referenceType);
        if (handlerType == null) {
            return null;
        }
        Object instance = handlerType.newInstance();
        return (IRemediationHandler) instance;
    }
}
