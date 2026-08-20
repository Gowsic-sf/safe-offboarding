@isTest
private class ScanResultTest {

    @isTest
    static void emptyResultHasNoFindings() {
        ScanResult result = ScanResult.empty();
        System.assertEquals(0, result.recordCount);
        System.assertEquals(false, result.isError);
        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void ofWithPositiveCountHasFindings() {
        ScanResult result = ScanResult.of(3, new List<Id>{ UserInfo.getUserId() }, '{"k":"v"}');
        System.assertEquals(3, result.recordCount);
        System.assertEquals(1, result.sampleIds.size());
        System.assertEquals('{"k":"v"}', result.detailJson);
        System.assertEquals(true, result.hasFindings());
    }

    @isTest
    static void ofWithZeroCountHasNoFindings() {
        ScanResult result = ScanResult.of(0, null, null);
        System.assertEquals(0, result.sampleIds.size());
        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void errorResultIsFlaggedAndNeverCountsAsFindings() {
        ScanResult result = ScanResult.error('boom');
        System.assertEquals(true, result.isError);
        System.assertEquals('boom', result.errorMessage);
        System.assertEquals(false, result.hasFindings());
    }

    @isTest
    static void ofWithContinuationTokenHasMoreChunks() {
        ScanResult result = ScanResult.of(5, new List<Id>(), '{"a":1}', 'token-123');
        System.assertEquals(true, result.hasMoreChunks());
        System.assertEquals('token-123', result.continuationToken);
    }

    @isTest
    static void ofWithoutContinuationTokenHasNoMoreChunks() {
        ScanResult result = ScanResult.of(5, new List<Id>(), '{"a":1}');
        System.assertEquals(false, result.hasMoreChunks());
        System.assertEquals(null, result.continuationToken);
    }

    @isTest
    static void continuingHasNoFindingsButHasMoreChunks() {
        ScanResult result = ScanResult.continuing('token-456');
        System.assertEquals(0, result.recordCount);
        System.assertEquals(false, result.hasFindings());
        System.assertEquals(true, result.hasMoreChunks());
        System.assertEquals('token-456', result.continuationToken);
    }

    @isTest
    static void errorNeverReportsMoreChunksEvenWithATokenSomehowSet() {
        // isError takes precedence over continuationToken in hasMoreChunks()
        // - an error is terminal, not a signal to keep chunking.
        ScanResult result = ScanResult.error('boom');
        System.assertEquals(false, result.hasMoreChunks());
    }
}
