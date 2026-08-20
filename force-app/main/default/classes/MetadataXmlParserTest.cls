@isTest
private class MetadataXmlParserTest {
  @isTest
  static void findAssignedToValuesCollectsEveryOccurrenceRegardlessOfType() {
    Dom.Document doc = new Dom.Document();
    doc.load(
      '<?xml version="1.0" encoding="UTF-8"?>' +
        '<AssignmentRules xmlns="http://soap.sforce.com/2006/04/metadata">' +
        '<assignmentRule><ruleEntry><assignedTo>user@example.com</assignedTo><assignedToType>User</assignedToType></ruleEntry>' +
        '<ruleEntry><assignedTo>SomeQueue</assignedTo><assignedToType>Queue</assignedToType></ruleEntry></assignmentRule>' +
        '</AssignmentRules>'
    );

    List<String> results = MetadataXmlParser.findAssignedToValues(doc);

    System.assertEquals(2, results.size());
    System.assert(results.contains('user@example.com'));
    System.assert(results.contains('SomeQueue'));
  }

  @isTest
  static void findAssignedToValuesReturnsEmptyListForDocumentWithNoMatches() {
    Dom.Document doc = new Dom.Document();
    doc.load(
      '<?xml version="1.0" encoding="UTF-8"?><AssignmentRules xmlns="http://soap.sforce.com/2006/04/metadata"/>'
    );

    List<String> results = MetadataXmlParser.findAssignedToValues(doc);

    System.assertEquals(0, results.size());
  }

  @isTest
  static void findUserApproverNamesOnlyIncludesTypeUser() {
    Dom.Document doc = new Dom.Document();
    doc.load(
      '<?xml version="1.0" encoding="UTF-8"?>' +
        '<ApprovalProcess xmlns="http://soap.sforce.com/2006/04/metadata">' +
        '<approvalStep><assignedApprover><approver><type>user</type><name>user@example.com</name></approver></assignedApprover></approvalStep>' +
        '<approvalStep><assignedApprover><approver><type>queue</type><name>SomeQueue</name></approver></assignedApprover></approvalStep>' +
        '</ApprovalProcess>'
    );

    List<String> results = MetadataXmlParser.findUserApproverNames(doc);

    System.assertEquals(1, results.size());
    System.assertEquals('user@example.com', results[0]);
  }

  @isTest
  static void findUserApproverNamesReturnsEmptyListWhenNoUserTypeApprovers() {
    Dom.Document doc = new Dom.Document();
    doc.load(
      '<?xml version="1.0" encoding="UTF-8"?>' +
        '<ApprovalProcess xmlns="http://soap.sforce.com/2006/04/metadata">' +
        '<approvalStep><assignedApprover><approver><type>queue</type><name>SomeQueue</name></approver></assignedApprover></approvalStep>' +
        '</ApprovalProcess>'
    );

    List<String> results = MetadataXmlParser.findUserApproverNames(doc);

    System.assertEquals(0, results.size());
  }
}
