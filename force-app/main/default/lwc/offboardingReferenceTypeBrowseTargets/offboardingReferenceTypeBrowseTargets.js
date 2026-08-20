// Which object/field to browse for a given finding/action row, so its
// "N record(s)" count can open the Record Browser pre-filtered - deliberately
// NOT comprehensive across all 19 reference types. Each scanner's own filter
// field was confirmed by reading its actual WHERE clause, not guessed;
// reference types skipped here (Manual_Shares, Hierarchy_Custom_Settings,
// Team_Membership, Territory_Assignment, and the 3 metadata-only ones with no
// sObject records at all) either target a dynamic, per-org object this
// checklist doesn't break out per-row, or - Territory_Assignment - aren't
// even a compile-time type in every org, matching why TerritoryRemediation-
// Handler never guesses at it either. Those rows just don't get a hyperlink;
// the count still shows as plain text.
//
// Shared between offboardingMigration (the checklist's own row count) and
// offboardingActionHistory (a completed/failed action's record count) - both
// surfaces describe the same underlying reference types via the same
// referenceType/targetObjectType fields, so the lookup lives in one place
// rather than being duplicated and drifting.
const FIXED_OBJECT_BROWSE_TARGETS = {
    Reports_Owned: { objectApiName: 'Report', filterField: 'OwnerId' },
    Scheduled_Apex_Jobs: { objectApiName: 'CronTrigger', filterField: 'OwnerId' },
    Pending_Approvals: { objectApiName: 'ProcessInstanceWorkitem', filterField: 'ActorId' },
    Delegated_Approver: { objectApiName: 'User', filterField: 'DelegatedApproverId' },
    Dashboard_Running_User: { objectApiName: 'Dashboard', filterField: 'RunningUserId' },
    Queue_Membership: { objectApiName: 'GroupMember', filterField: 'UserOrGroupId' },
    Public_Group_Membership: { objectApiName: 'GroupMember', filterField: 'UserOrGroupId' },
    Direct_Reports: { objectApiName: 'User', filterField: 'ManagerId' },
    Omni_Channel_Field_Service: { objectApiName: 'ServiceResource', filterField: 'RelatedRecordId' }
};

// Per-object breakdown rows (Record_Ownership/Files_And_Content/Chatter) -
// the object comes from the row's own targetObjectType, keyed here only for
// the filter field. Record_Ownership uses OwnerId for every object it can
// report on (the scanner itself only ever enumerates objects that HAVE an
// OwnerId field), so it's a single entry, not one per possible object.
const PER_OBJECT_FILTER_FIELD = {
    Record_Ownership: 'OwnerId',
    'Files_And_Content::ContentDocument': 'OwnerId',
    'Files_And_Content::ContentWorkspaceMember': 'MemberId',
    'Chatter::CollaborationGroup': 'OwnerId',
    'Chatter::CollaborationGroupMember': 'MemberId',
    'Chatter::EntitySubscription': 'SubscriberId'
};

export function getBrowseTarget(row) {
    const fixed = FIXED_OBJECT_BROWSE_TARGETS[row.referenceType];
    if (fixed) {
        return fixed;
    }
    if (row.referenceType === 'Record_Ownership' && row.targetObjectType) {
        return { objectApiName: row.targetObjectType, filterField: PER_OBJECT_FILTER_FIELD.Record_Ownership };
    }
    const perObjectField = PER_OBJECT_FILTER_FIELD[`${row.referenceType}::${row.targetObjectType}`];
    if (perObjectField && row.targetObjectType) {
        return { objectApiName: row.targetObjectType, filterField: perObjectField };
    }
    return null;
}
