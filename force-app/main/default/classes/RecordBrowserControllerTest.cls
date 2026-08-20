@isTest
private class RecordBrowserControllerTest {

    @isTest
    static void getObjectMetadataReturnsIdAndNameForAnObjectThatHasOne() {
        Test.startTest();
        RecordBrowserController.ObjectMetadataDto dto = RecordBrowserController.getObjectMetadata('User');
        Test.stopTest();

        System.assertEquals('User', dto.objectApiName);
        System.assertEquals(new List<String>{ 'Id', 'Name' }, dto.defaultFieldApiNames);
    }

    @isTest
    static void getObjectMetadataReturnsIdOnlyForAnObjectWithNoNameField() {
        Test.startTest();
        RecordBrowserController.ObjectMetadataDto dto = RecordBrowserController.getObjectMetadata('PermissionSetAssignment');
        Test.stopTest();

        System.assertEquals(new List<String>{ 'Id' }, dto.defaultFieldApiNames);
    }

    @isTest
    static void getObjectMetadataRejectsAnUnknownObject() {
        Boolean threw = false;
        try {
            RecordBrowserController.getObjectMetadata('NotARealObject__x');
        } catch (RecordBrowserController.RecordBrowserException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void getObjectMetadataRejectsABlankObjectName() {
        Boolean threw = false;
        try {
            RecordBrowserController.getObjectMetadata('');
        } catch (RecordBrowserController.RecordBrowserException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void queryRecordsReturnsRequestedFieldsInOrderWithIdPrepended() {
        User target = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        RecordBrowserController.QueryResultDto result = RecordBrowserController.queryRecords(
            'User', new List<String>{ 'Name', 'Email' }, 'Id', String.valueOf(target.Id), 0
        );
        Test.stopTest();

        System.assertEquals(new List<String>{ 'Id', 'Name', 'Email' }, result.fieldApiNames);
        System.assertEquals(1, result.rows.size());
        System.assertEquals(target.Id, result.rows[0].recordId);
        System.assertEquals(0, result.skippedFields.size());
    }

    @isTest
    static void queryRecordsDoesNotDuplicateIdWhenExplicitlyRequested() {
        Test.startTest();
        RecordBrowserController.QueryResultDto result = RecordBrowserController.queryRecords(
            'User', new List<String>{ 'Id', 'Name' }, null, null, 0
        );
        Test.stopTest();

        System.assertEquals(new List<String>{ 'Id', 'Name' }, result.fieldApiNames);
    }

    @isTest
    static void queryRecordsSkipsAnUnknownFieldRatherThanFailingTheWholeQuery() {
        Test.startTest();
        RecordBrowserController.QueryResultDto result = RecordBrowserController.queryRecords(
            'User', new List<String>{ 'Name', 'NotARealField__x' }, null, null, 0
        );
        Test.stopTest();

        System.assertEquals(new List<String>{ 'Id', 'Name' }, result.fieldApiNames);
        System.assertEquals(1, result.skippedFields.size());
        System.assert(result.skippedFields[0].contains('NotARealField__x'));
    }

    // Regression-shaped test proving the describe-driven allowlist actually
    // rejects a field name that doesn't resolve to a real field, rather
    // than ever letting it reach the dynamic query string - the exact
    // SOQL-injection-adjacent path the global CLAUDE.md's dynamic-SOQL rule
    // exists to close off.
    @isTest
    static void queryRecordsRejectsAnInjectionAttemptAsAnUnknownFieldNotAsASyntaxError() {
        Test.startTest();
        RecordBrowserController.QueryResultDto result = RecordBrowserController.queryRecords(
            'User', new List<String>{ 'Name', 'Id FROM User)) OR (SELECT Id FROM User' }, null, null, 0
        );
        Test.stopTest();

        System.assertEquals(new List<String>{ 'Id', 'Name' }, result.fieldApiNames);
        System.assertEquals(1, result.skippedFields.size());
    }

    @isTest
    static void queryRecordsRejectsAnUnknownObjectBeforeAnyQueryRuns() {
        Boolean threw = false;
        try {
            RecordBrowserController.queryRecords('NotARealObject__x', new List<String>{ 'Name' }, null, null, 0);
        } catch (RecordBrowserController.RecordBrowserException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void queryRecordsRejectsAnUnknownFilterField() {
        Boolean threw = false;
        try {
            RecordBrowserController.queryRecords(
                'User', new List<String>{ 'Name' }, 'NotARealFilterField__x', 'x', 0
            );
        } catch (RecordBrowserController.RecordBrowserException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void queryRecordsRejectsMoreThanTheFieldCap() {
        List<String> tooManyFields = new List<String>();
        for (Integer i = 0; i < 30; i++) {
            tooManyFields.add('Name');
        }

        Boolean threw = false;
        try {
            RecordBrowserController.queryRecords('User', tooManyFields, null, null, 0);
        } catch (RecordBrowserController.RecordBrowserException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void queryRecordsFiltersByTheGivenFieldAndValue() {
        User target = OffboardingTestDataFactory.createUserWithProfile('Standard User');
        User other = OffboardingTestDataFactory.createUserWithProfile('Standard User');

        Test.startTest();
        RecordBrowserController.QueryResultDto result = RecordBrowserController.queryRecords(
            'User', new List<String>{ 'Name' }, 'Id', String.valueOf(target.Id), 0
        );
        Test.stopTest();

        System.assertEquals(1, result.rows.size());
        System.assertEquals(target.Id, result.rows[0].recordId);
    }

    @isTest
    static void queryRecordsReturnsHasMoreTrueWhenAFullPagePlusOneExists() {
        RecordBrowserController.pageSize = 3;
        List<User> users = new List<User>();
        for (Integer i = 0; i < 5; i++) {
            users.add(OffboardingTestDataFactory.createUserWithProfile('Standard User'));
        }
        Set<Id> newIds = new Map<Id, User>(users).keySet();

        Test.startTest();
        RecordBrowserController.QueryResultDto page1 = RecordBrowserController.queryRecords(
            'User', new List<String>{ 'Name' }, null, null, 0
        );
        Test.stopTest();

        // Governed purely by pageSize, not by these specific 5 users (the
        // org may have other Standard Users) - just prove the cap and the
        // hasMore flag are internally consistent with each other.
        System.assertEquals(3, page1.rows.size());
        System.assertEquals(true, page1.hasMore);
    }

    @isTest
    static void queryRecordsPagesForwardWithOffset() {
        RecordBrowserController.pageSize = 1;
        List<User> users = new List<User>{
            OffboardingTestDataFactory.createUserWithProfile('Standard User'),
            OffboardingTestDataFactory.createUserWithProfile('Standard User')
        };

        Test.startTest();
        RecordBrowserController.QueryResultDto page1 = RecordBrowserController.queryRecords(
            'User', new List<String>{ 'Name' }, null, null, 0
        );
        RecordBrowserController.QueryResultDto page2 = RecordBrowserController.queryRecords(
            'User', new List<String>{ 'Name' }, null, null, 1
        );
        Test.stopTest();

        System.assertEquals(1, page1.rows.size());
        System.assertEquals(1, page2.rows.size());
        System.assertNotEquals(page1.rows[0].recordId, page2.rows[0].recordId);
    }

    // Database.queryWithBinds() type-checks bind values strictly against
    // the target field's Apex type - a client always sends filter values as
    // plain strings, so a Boolean field needs real coercion, not just a
    // pass-through bind. Found live: IsActive = 'true' as a raw String
    // threw "Invalid bind expression type of String for column of type
    // Boolean" before this was added.
    @isTest
    static void queryRecordsCoercesAStringFilterValueToTheFieldsRealBooleanType() {
        Test.startTest();
        RecordBrowserController.QueryResultDto result = RecordBrowserController.queryRecords(
            'User', new List<String>{ 'Name', 'IsActive' }, 'IsActive', 'true', 0
        );
        Test.stopTest();

        System.assert(result.rows.size() > 0);
    }

    @isTest
    static void queryRecordsRejectsAnUncoercibleFilterValueWithAClearMessage() {
        // Boolean.valueOf() quietly returns false for any non-"true" string
        // rather than throwing, so this uses a DateTime field instead,
        // where Datetime.valueOf() genuinely does throw on a bad value.
        Boolean threw = false;
        try {
            RecordBrowserController.queryRecords(
                'User', new List<String>{ 'Name' }, 'LastLoginDate', 'not-a-date', 0
            );
        } catch (RecordBrowserController.RecordBrowserException ex) {
            threw = true;
            System.assert(ex.getMessage().contains('not-a-date'));
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void queryRecordsRejectsAFilterFieldWithNoValue() {
        Boolean threw = false;
        try {
            RecordBrowserController.queryRecords('User', new List<String>{ 'Name' }, 'Id', null, 0);
        } catch (RecordBrowserController.RecordBrowserException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }

    @isTest
    static void queryRecordsRejectsEmptyFieldList() {
        Boolean threw = false;
        try {
            RecordBrowserController.queryRecords('User', new List<String>(), null, null, 0);
        } catch (RecordBrowserController.RecordBrowserException ex) {
            threw = true;
        }
        System.assertEquals(true, threw);
    }
}
