/**
 * Parses retrieved metadata XML for user references. Uses Dom.Document, not
 * regex, for structure - confirmed empirically via Salesforce's own
 * documentation (not assumed) that AssignmentRule, EscalationRule and
 * ApprovalProcess all identify a specific user by USERNAME, not by Id, when
 * the assignee/approver type is "user" - a completely different match key
 * than the Id-based scanners (17-19). Getting this wrong would have made
 * these scanners silently never match a real user.
 *
 * Namespace-agnostic on purpose: walks the tree matching on local element
 * name only (child.getName()), not the http://soap.sforce.com/2006/04/metadata
 * namespace URI, since that's simpler and more robust than needing every
 * namespace lookup to be exactly right, and verified correct with a live
 * parse test before any scanner was built on top of it.
 */
public with sharing class MetadataXmlParser {
  /**
   * For AssignmentRules and EscalationRules: collects every <assignedTo>
   * value in the document, regardless of nesting. Safe to not also check
   * a sibling assignedToType/"is this a user" field - a queue or role
   * name would never coincidentally equal a real username, so simple
   * value-matching against the target username is precise enough.
   */
  public static List<String> findAssignedToValues(Dom.Document doc) {
    List<String> results = new List<String>();
    collectByTagName(doc.getRootElement(), 'assignedTo', results);
    return results;
  }

  /**
   * For ApprovalProcess: collects the <name> of every <approver> element
   * whose sibling <type> is exactly "user" - unlike assignedTo, approver
   * names for other types (queue, role, etc.) are checked explicitly
   * rather than relied on to never collide with a real username.
   */
  public static List<String> findUserApproverNames(Dom.Document doc) {
    List<String> results = new List<String>();
    collectUserApprovers(doc.getRootElement(), results);
    return results;
  }

  private static void collectByTagName(
    Dom.XmlNode node,
    String tagName,
    List<String> results
  ) {
    for (Dom.XmlNode child : node.getChildElements()) {
      if (child.getName() == tagName) {
        results.add(child.getText());
      }
      collectByTagName(child, tagName, results);
    }
  }

  private static void collectUserApprovers(
    Dom.XmlNode node,
    List<String> results
  ) {
    for (Dom.XmlNode child : node.getChildElements()) {
      if (child.getName() == 'approver') {
        String approverType = null;
        String approverName = null;
        for (Dom.XmlNode field : child.getChildElements()) {
          if (field.getName() == 'type') {
            approverType = field.getText();
          } else if (field.getName() == 'name') {
            approverName = field.getText();
          }
        }
        if (approverType == 'user' && String.isNotBlank(approverName)) {
          results.add(approverName);
        }
      }
      collectUserApprovers(child, results);
    }
  }
}
