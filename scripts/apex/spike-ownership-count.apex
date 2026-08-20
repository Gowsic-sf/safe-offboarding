Integer queryableWithOwner = 0;
Integer total = 0;
Map<String, Schema.SObjectType> gd = Schema.getGlobalDescribe();
for (String key : gd.keySet()) {
    Schema.DescribeSObjectResult d = gd.get(key).getDescribe();
    if (!d.isQueryable()) {
        continue;
    }
    total++;
    Map<String, Schema.SObjectField> fields = d.fields.getMap();
    if (fields.containsKey('ownerid')) {
        queryableWithOwner++;
    }
}
System.debug('Total queryable sObjects: ' + total);
System.debug('Queryable sObjects with OwnerId: ' + queryableWithOwner);
System.debug('Chunk math @ 100 SOQL/txn: ' + Math.ceil((Decimal) queryableWithOwner / 100) + ' Queueable iterations minimum for one COUNT() per object');
