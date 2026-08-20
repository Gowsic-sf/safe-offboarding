@isTest
private class RemediationOutcomeTest {

    @isTest
    static void successFactoryBuildsNonErrorOutcome() {
        RemediationOutcome outcome = RemediationOutcome.success(5);

        System.assertEquals(5, outcome.recordsAffected);
        System.assertEquals(false, outcome.isError);
        System.assertEquals(null, outcome.errorMessage);
    }

    @isTest
    static void errorFactoryBuildsErrorOutcome() {
        RemediationOutcome outcome = RemediationOutcome.error('boom');

        System.assertEquals(0, outcome.recordsAffected);
        System.assertEquals(true, outcome.isError);
        System.assertEquals('boom', outcome.errorMessage);
    }

    @isTest
    static void twoArgSuccessFactoryLeavesPartialFailureMessageNull() {
        RemediationOutcome outcome = RemediationOutcome.success(5, 'snap');

        System.assertEquals('snap', outcome.snapshotJson);
        System.assertEquals(null, outcome.partialFailureMessage);
    }

    @isTest
    static void threeArgSuccessFactoryJoinsNonEmptyPartialFailures() {
        RemediationOutcome outcome = RemediationOutcome.success(
            10, 'snap', new List<String>{ 'rec1: bad', 'rec2: bad' }
        );

        System.assertEquals(10, outcome.recordsAffected);
        System.assertEquals(false, outcome.isError);
        System.assertEquals('snap', outcome.snapshotJson);
        System.assertEquals('rec1: bad; rec2: bad', outcome.partialFailureMessage);
    }

    @isTest
    static void threeArgSuccessFactoryWithEmptyFailuresMatchesTwoArgFactory() {
        RemediationOutcome outcome = RemediationOutcome.success(10, 'snap', new List<String>());

        System.assertEquals(null, outcome.partialFailureMessage);
    }

    @isTest
    static void threeArgSuccessFactoryToleratesNullFailuresList() {
        RemediationOutcome outcome = RemediationOutcome.success(10, null, null);

        System.assertEquals(null, outcome.partialFailureMessage);
    }

    @isTest
    static void successFactoriesLeaveFailureEntriesAsAnEmptyListWhenNoneAreGiven() {
        System.assertEquals(0, RemediationOutcome.success(5).failureEntries.size());
        System.assertEquals(0, RemediationOutcome.success(5, 'snap').failureEntries.size());
        System.assertEquals(0, RemediationOutcome.success(5, 'snap', null).failureEntries.size());
    }

    @isTest
    static void threeArgSuccessFactoryKeepsTheRawUnjoinedFailureEntries() {
        List<String> entries = new List<String>{ 'EmailTemplate 00XdN000001TNifUAG: bad name', 'EmailTemplate 00XdN000001TNigUAG: bad name' };

        RemediationOutcome outcome = RemediationOutcome.success(10, null, entries);

        System.assertEquals(2, outcome.failureEntries.size());
        System.assertEquals(entries[0], outcome.failureEntries[0]);
        System.assertEquals(entries[1], outcome.failureEntries[1]);
    }

    @isTest
    static void oneArgErrorFactoryLeavesFailureEntriesEmpty() {
        RemediationOutcome outcome = RemediationOutcome.error('boom');

        System.assertEquals(0, outcome.failureEntries.size());
    }

    @isTest
    static void twoArgErrorFactoryCarriesTheRawFailureEntriesThrough() {
        List<String> entries = new List<String>{ 'EmailTemplate 00XdN000001TNifUAG: bad name' };

        RemediationOutcome outcome = RemediationOutcome.error('boom', entries);

        System.assertEquals(true, outcome.isError);
        System.assertEquals('boom', outcome.errorMessage);
        System.assertEquals(1, outcome.failureEntries.size());
        System.assertEquals(entries[0], outcome.failureEntries[0]);
    }
}
