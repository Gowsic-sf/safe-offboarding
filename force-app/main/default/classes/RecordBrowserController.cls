/**
 * Backs the standalone Record Browser page (offboardingRecordBrowser) -
 * a generic, describe-driven object browser opened from a finding's record
 * count. Deliberately NOT reference-type-aware: the ~19 scanners' own
 * filter logic (which field identifies "records referencing this user")
 * is bespoke per scanner/handler and not exposed as a reusable service
 * anywhere in this package, so this class only ever receives an already-
 * validated (objectApiName, filterField, filterValue) triple from whatever
 * opened it - it has no idea what a "finding" is.
 *
 * Every object/field name that ends up in dynamic SOQL is validated against
 * Schema.getGlobalDescribe()/describe.fields.getMap() first - a name that
 * doesn't resolve to a real describe entry is rejected before it ever
 * reaches a query string. The only client-supplied VALUE (the filter
 * value) is always passed through Database.queryWithBinds()'s bind map,
 * never concatenated. Every query runs WITH AccessLevel.USER_MODE.
 */
public with sharing class RecordBrowserController {

    public class RecordBrowserException extends Exception {}

    // Bulkified page size - never loads more than this into memory or the
    // browser DOM in one call; the LWC pages further via offset.
    @TestVisible
    private static Integer pageSize = 200;

    private static final Integer MAX_FIELDS = 25;

    public class ObjectMetadataDto {
        @AuraEnabled public String objectApiName;
        @AuraEnabled public String objectLabel;
        @AuraEnabled public List<String> defaultFieldApiNames;
    }

    public class QueryResultDto {
        @AuraEnabled public List<String> fieldApiNames;
        @AuraEnabled public List<RecordRowDto> rows;
        @AuraEnabled public Boolean hasMore;
        @AuraEnabled public List<String> skippedFields;
    }

    public class RecordRowDto {
        @AuraEnabled public Id recordId;
        @AuraEnabled public List<String> values;
    }

    // Called once when the browser page loads, before any query - confirms
    // the object is real/accessible and picks a sensible starting column
    // set (Id + Name when the object has one, Id alone when it doesn't -
    // several objects this package's own findings point at, like
    // PermissionSetAssignment or *Share objects, have no Name field).
    @AuraEnabled
    public static ObjectMetadataDto getObjectMetadata(String objectApiName) {
        Schema.DescribeSObjectResult describe = describeObjectOrThrow(objectApiName);
        if (!describe.isAccessible()) {
            throw new RecordBrowserException('You do not have access to ' + describe.getName() + '.');
        }

        ObjectMetadataDto dto = new ObjectMetadataDto();
        dto.objectApiName = describe.getName();
        dto.objectLabel = describe.getLabel();
        dto.defaultFieldApiNames = new List<String>{ 'Id' };
        Map<String, Schema.SObjectField> fieldMap = describe.fields.getMap();
        if (fieldMap.containsKey('name') && fieldMap.get('name').getDescribe().isAccessible()) {
            dto.defaultFieldApiNames.add('Name');
        }
        return dto;
    }

    @AuraEnabled
    public static QueryResultDto queryRecords(
        String objectApiName,
        List<String> fieldApiNames,
        String filterFieldApiName,
        String filterValue,
        Integer offset
    ) {
        if (fieldApiNames == null || fieldApiNames.isEmpty()) {
            throw new RecordBrowserException('At least one field is required.');
        }
        if (fieldApiNames.size() > MAX_FIELDS) {
            throw new RecordBrowserException('Too many fields - ' + MAX_FIELDS + ' max.');
        }

        Schema.DescribeSObjectResult describe = describeObjectOrThrow(objectApiName);
        if (!describe.isAccessible()) {
            throw new RecordBrowserException('You do not have access to ' + describe.getName() + '.');
        }
        Map<String, Schema.SObjectField> fieldMap = describe.fields.getMap();

        List<String> safeFields = new List<String>();
        List<String> skipped = new List<String>();
        for (String requested : fieldApiNames) {
            Schema.SObjectField field = String.isBlank(requested) ? null : fieldMap.get(requested.toLowerCase());
            if (field == null) {
                skipped.add(requested + ' (not a real field on ' + describe.getName() + ')');
                continue;
            }
            Schema.DescribeFieldResult fieldDescribe = field.getDescribe();
            if (!fieldDescribe.isAccessible()) {
                skipped.add(fieldDescribe.getName() + ' (no field-level access)');
                continue;
            }
            // Canonical casing from the describe result, never the raw
            // client-supplied string - belt-and-suspenders alongside the
            // allowlist check itself.
            safeFields.add(fieldDescribe.getName());
        }
        if (!safeFields.contains('Id')) {
            safeFields.add(0, 'Id');
        }

        Integer safeOffset = offset == null || offset < 0 ? 0 : offset;

        String query = 'SELECT ' + String.join(safeFields, ', ') + ' FROM ' + describe.getName();
        Map<String, Object> binds = new Map<String, Object>();
        if (String.isNotBlank(filterFieldApiName)) {
            Schema.SObjectField filterField = fieldMap.get(filterFieldApiName.toLowerCase());
            if (filterField == null) {
                throw new RecordBrowserException('Unknown filter field: ' + filterFieldApiName);
            }
            if (filterValue == null) {
                throw new RecordBrowserException('A filter value is required when a filter field is set.');
            }
            query += ' WHERE ' + filterField.getDescribe().getName() + ' = :filterValue';
            // Database.queryWithBinds() type-checks bind values strictly
            // against the target field's Apex type - a String bind against
            // a Boolean/Number/Date field is rejected outright (confirmed
            // live: IsActive = 'true' as a String threw). The client always
            // sends filter values as plain strings (URL state, a text
            // input), so they're coerced here to match what the field
            // actually expects.
            binds.put('filterValue', coerceFilterValue(filterValue, filterField.getDescribe()));
        }
        // pageSize/safeOffset are typed Integers, not client-supplied
        // strings, so embedding them directly is safe regardless - Apex's
        // own type system rules out string injection here.
        query += ' ORDER BY Id LIMIT ' + (pageSize + 1) + ' OFFSET ' + safeOffset;

        List<SObject> records;
        try {
            records = Database.queryWithBinds(query, binds, AccessLevel.USER_MODE);
        } catch (Exception ex) {
            throw new RecordBrowserException(ex.getMessage());
        }

        Boolean hasMore = records.size() > pageSize;
        if (hasMore) {
            records.remove(records.size() - 1);
        }

        QueryResultDto result = new QueryResultDto();
        result.fieldApiNames = safeFields;
        result.hasMore = hasMore;
        result.skippedFields = skipped;
        result.rows = new List<RecordRowDto>();
        for (SObject record : records) {
            RecordRowDto row = new RecordRowDto();
            row.recordId = record.Id;
            row.values = new List<String>();
            for (String fieldName : safeFields) {
                Object value = record.get(fieldName);
                row.values.add(value == null ? '' : String.valueOf(value));
            }
            result.rows.add(row);
        }
        return result;
    }

    private static Schema.DescribeSObjectResult describeObjectOrThrow(String objectApiName) {
        if (String.isBlank(objectApiName)) {
            throw new RecordBrowserException('An object API name is required.');
        }
        Schema.SObjectType sObjectType = Schema.getGlobalDescribe().get(objectApiName);
        if (sObjectType == null) {
            throw new RecordBrowserException('Unknown object: ' + objectApiName);
        }
        return sObjectType.getDescribe();
    }

    // Id/Reference/String/Picklist/Email/Phone/TextArea and anything else
    // not listed explicitly all accept a plain String bind value directly -
    // only the types below need converting away from the String the client
    // always sends.
    private static Object coerceFilterValue(String rawValue, Schema.DescribeFieldResult fieldDescribe) {
        Schema.DisplayType fieldType = fieldDescribe.getType();
        try {
            if (fieldType == Schema.DisplayType.Boolean) {
                return Boolean.valueOf(rawValue);
            }
            if (fieldType == Schema.DisplayType.Integer) {
                return Integer.valueOf(rawValue);
            }
            if (fieldType == Schema.DisplayType.Double
                || fieldType == Schema.DisplayType.Currency
                || fieldType == Schema.DisplayType.Percent) {
                return Decimal.valueOf(rawValue);
            }
            if (fieldType == Schema.DisplayType.Date) {
                return Date.valueOf(rawValue);
            }
            if (fieldType == Schema.DisplayType.DateTime) {
                return Datetime.valueOf(rawValue);
            }
        } catch (Exception ex) {
            throw new RecordBrowserException(
                '"' + rawValue + '" is not a valid value for ' + fieldDescribe.getName() + ' (' + fieldType + ').'
            );
        }
        return rawValue;
    }
}
