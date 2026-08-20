@isTest
private class RemediationHandlerRegistryTest {

    @isTest
    static void hasHandlerIsTrueForRegisteredReferenceTypes() {
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Record_Ownership'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Manual_Shares'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Queue_Membership'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Public_Group_Membership'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Direct_Reports'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Delegated_Approver'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Reports_Owned'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Team_Membership'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Territory_Assignment'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Hierarchy_Custom_Settings'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Scheduled_Apex_Jobs'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Files_And_Content'));
        System.assertEquals(true, RemediationHandlerRegistry.hasHandler('Chatter'));
    }

    // Approval_Process_Approvers stays permanently unsupported (editing a
    // subscriber's own ApprovalProcess is Metadata-API territory this
    // package deliberately never touches) - a more durable "known
    // unsupported" fixture than a Data/Config-layer type that might grow a
    // handler later.
    @isTest
    static void hasHandlerIsFalseForUnsupportedReferenceType() {
        System.assertEquals(false, RemediationHandlerRegistry.hasHandler('Approval_Process_Approvers'));
    }

    @isTest
    static void getHandlerReturnsCorrectInstanceType() {
        System.assert(RemediationHandlerRegistry.getHandler('Record_Ownership') instanceof OwnershipRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Manual_Shares') instanceof ManualShareRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Queue_Membership') instanceof QueueMembershipRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Public_Group_Membership') instanceof PublicGroupRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Direct_Reports') instanceof DirectReportsRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Delegated_Approver') instanceof DelegatedApproverRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Reports_Owned') instanceof ReportsOwnedRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Team_Membership') instanceof TeamMembershipRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Territory_Assignment') instanceof TerritoryRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Hierarchy_Custom_Settings') instanceof HierarchySettingRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Scheduled_Apex_Jobs') instanceof ScheduledJobRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Files_And_Content') instanceof FilesContentRemediationHandler);
        System.assert(RemediationHandlerRegistry.getHandler('Chatter') instanceof ChatterRemediationHandler);
    }

    @isTest
    static void getHandlerReturnsNullForUnsupportedReferenceType() {
        System.assertEquals(null, RemediationHandlerRegistry.getHandler('Approval_Process_Approvers'));
    }
}
