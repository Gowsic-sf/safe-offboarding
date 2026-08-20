/**
 * Read-only object-level CRUD check on a proposed reassignment TARGET user,
 * surfaced in the console before the admin commits to a Reassign so a bad
 * target is caught up front rather than discovered later.
 *
 * Checked via ObjectPermissions joined through the target's own
 * PermissionSetAssignments (which includes their profile's implicit
 * permission set - every Profile has a hidden owned PermissionSet that
 * carries its object permissions, so this query sees profile-granted access
 * too, not just explicit permission set assignments). Ownership of a record
 * does NOT by itself grant a user the ability to see or edit it - CRUD is
 * evaluated before sharing, so a user reassigned records on an object their
 * profile/permission sets don't grant Read on would receive ownership of
 * records they can never open. This is the actual, checkable gate; nothing
 * else in the platform prevents that outcome silently, so the console must.
 *
 * Deliberately does NOT attempt to show the object's org-wide default
 * sharing model - Apex has no direct runtime API for that (Schema.
 * DescribeSObjectResult exposes no such method; it's Metadata-API-only
 * territory, a much heavier round-trip than a synchronous UI check
 * justifies here). CRUD is the part that actually determines whether the
 * target can see their own newly-owned records, which is the concrete risk
 * this class exists to catch.
 *
 * A handful of objects (EmailTemplate, Dashboard, and similar) don't
 * participate in the standard ObjectPermissions model at all - access is
 * governed by folder sharing or a system permission like "Manage Public
 * Templates" instead, so ObjectPermissions has zero rows for them for ANY
 * profile or permission set, org-wide. Checking those the same way as a
 * normal object would make every user, including a System Administrator,
 * look like they have no access - a false positive, not a real gap. Before
 * trusting a target user's own zero-row result, this class first checks
 * whether the object has any ObjectPermissions rows at all (for anyone) and
 * treats "none anywhere" as "not checkable here" rather than "no access".
 */
public with sharing class TargetUserAccessChecker {

    public class AccessInfo {
        @AuraEnabled public String objectApiName;
        @AuraEnabled public String objectLabel;
        @AuraEnabled public Boolean hasReadAccess;
        @AuraEnabled public Boolean hasEditAccess;
        @AuraEnabled public Boolean checkApplicable;
        @AuraEnabled public String message;
    }

    @AuraEnabled
    public static List<AccessInfo> checkAccess(Id targetUserId, List<String> objectApiNames) {
        List<AccessInfo> results = new List<AccessInfo>();
        if (targetUserId == null || objectApiNames == null || objectApiNames.isEmpty()) {
            return results;
        }

        // Same describe-driven whitelist pattern used by every handler/
        // scanner in this codebase - never trust a raw object name string
        // into a query without validating it against the global describe
        // first.
        Map<String, Schema.SObjectType> validTypesByName = new Map<String, Schema.SObjectType>();
        for (String objectApiName : objectApiNames) {
            Schema.SObjectType targetType = Schema.getGlobalDescribe().get(objectApiName);
            if (targetType != null) {
                validTypesByName.put(targetType.getDescribe().getName(), targetType);
            }
        }
        if (validTypesByName.isEmpty()) {
            return results;
        }

        Set<String> objectsWithAnyPermissionRows = new Set<String>();
        for (AggregateResult ar : [
            SELECT SobjectType so
            FROM ObjectPermissions
            WHERE SobjectType IN :validTypesByName.keySet()
            WITH USER_MODE
            GROUP BY SobjectType
        ]) {
            objectsWithAnyPermissionRows.add((String) ar.get('so'));
        }

        Map<String, Boolean> readByObject = new Map<String, Boolean>();
        Map<String, Boolean> editByObject = new Map<String, Boolean>();
        for (String objectApiName : validTypesByName.keySet()) {
            readByObject.put(objectApiName, false);
            editByObject.put(objectApiName, false);
        }

        for (ObjectPermissions perm : [
            SELECT SobjectType, PermissionsRead, PermissionsEdit
            FROM ObjectPermissions
            WHERE SobjectType IN :validTypesByName.keySet()
            AND ParentId IN (SELECT PermissionSetId FROM PermissionSetAssignment WHERE AssigneeId = :targetUserId)
            WITH USER_MODE
        ]) {
            // Permission sets are additive - a user with Read via one
            // assignment and Edit via another has both, so OR rather than
            // overwrite across multiple ObjectPermissions rows for the same
            // object.
            if (perm.PermissionsRead) {
                readByObject.put(perm.SobjectType, true);
            }
            if (perm.PermissionsEdit) {
                editByObject.put(perm.SobjectType, true);
            }
        }

        for (String objectApiName : validTypesByName.keySet()) {
            String objectLabel = validTypesByName.get(objectApiName).getDescribe().getLabel();
            Boolean checkApplicable = objectsWithAnyPermissionRows.contains(objectApiName);
            Boolean hasRead = checkApplicable ? readByObject.get(objectApiName) : null;
            Boolean hasEdit = checkApplicable ? editByObject.get(objectApiName) : null;

            AccessInfo info = new AccessInfo();
            info.objectApiName = objectApiName;
            info.objectLabel = objectLabel;
            info.hasReadAccess = hasRead;
            info.hasEditAccess = hasEdit;
            info.checkApplicable = checkApplicable;
            info.message = checkApplicable
                ? buildMessage(objectLabel, hasRead, hasEdit)
                : buildNotApplicableMessage(objectLabel);
            results.add(info);
        }
        return results;
    }

    private static String buildMessage(String objectLabel, Boolean hasReadAccess, Boolean hasEditAccess) {
        if (!hasReadAccess) {
            return 'This user\'s profile/permission sets don\'t grant access to ' + objectLabel +
                ' - they won\'t be able to see these records even after reassignment, until their permissions are updated.';
        }
        if (!hasEditAccess) {
            return 'This user can view ' + objectLabel + ' records but not edit them.';
        }
        return null;
    }

    private static String buildNotApplicableMessage(String objectLabel) {
        return objectLabel + ' access isn\'t controlled by standard object permissions (it uses folder ' +
            'sharing or a separate "Manage" permission instead), so it can\'t be checked here - verify the ' +
            'target user\'s access separately.';
    }
}
