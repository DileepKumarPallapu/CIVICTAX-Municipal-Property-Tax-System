@IsTest
private class CivicTaxUserMappingTriggerTest {
    private static Contact createContact(String lastName) {
        Account accountRecord = new Account(Name = lastName + ' Mapping Account');
        insert accountRecord;
        Contact contactRecord = new Contact(
            LastName = lastName,
            AccountId = accountRecord.Id
        );
        insert contactRecord;
        return contactRecord;
    }

    private static CivicTax_User__c createMapping(String civicTaxId, Id contactId) {
        return new CivicTax_User__c(
            CivicTax_ID__c = civicTaxId,
            Full_Name__c = 'Mapping Test',
            Salesforce_Contact_ID__c = String.valueOf(contactId),
            Role__c = 'CITIZEN',
            Account_Status__c = 'ACTIVE'
        );
    }

    @IsTest
    static void validMappingResolvesExistingContact() {
        Contact contactRecord = createContact('Valid Mapping');
        CivicTax_User__c mapping = createMapping(
            'mapping-valid-user',
            contactRecord.Id
        );
        insert mapping;

        CivicTaxSecurityService.setRequestIdentity(mapping.CivicTax_ID__c);
        System.assertEquals(
            contactRecord.Id,
            CivicTaxSecurityService.getCurrentCitizenContactId()
        );
        CivicTaxSecurityService.clearRequestIdentity();
    }

    @IsTest
    static void invalidContactIdIsRejected() {
        CivicTax_User__c mapping = new CivicTax_User__c(
            CivicTax_ID__c = 'mapping-invalid-contact',
            Full_Name__c = 'Invalid Mapping',
            Salesforce_Contact_ID__c = 'not-a-contact-id',
            Role__c = 'CITIZEN',
            Account_Status__c = 'ACTIVE'
        );
        Database.SaveResult result = Database.insert(mapping, false);
        System.assertEquals(false, result.isSuccess());
        System.assert(result.getErrors().size() > 0);
    }

    @IsTest
    static void nonContactSalesforceIdIsRejected() {
        Account accountRecord = new Account(Name = 'Wrong Object Mapping');
        insert accountRecord;
        CivicTax_User__c mapping = createMapping(
            'mapping-wrong-object',
            accountRecord.Id
        );

        Database.SaveResult result = Database.insert(mapping, false);
        System.assertEquals(false, result.isSuccess());
        System.assert(result.getErrors().size() > 0);
    }

    @IsTest
    static void duplicateContactIsRejectedOnInsertAndUpdate() {
        Contact firstContact = createContact('Duplicate Mapping One');
        Contact secondContact = createContact('Duplicate Mapping Two');
        CivicTax_User__c firstMapping = createMapping(
            'mapping-duplicate-owner',
            firstContact.Id
        );
        CivicTax_User__c secondMapping = createMapping(
            'mapping-duplicate-candidate',
            secondContact.Id
        );
        insert new List<CivicTax_User__c>{ firstMapping, secondMapping };

        CivicTax_User__c duplicateOnInsert = createMapping(
            'mapping-duplicate-insert',
            firstContact.Id
        );
        Database.SaveResult insertResult = Database.insert(duplicateOnInsert, false);
        System.assertEquals(false, insertResult.isSuccess());

        secondMapping.Salesforce_Contact_ID__c = String.valueOf(firstContact.Id);
        Database.SaveResult updateResult = Database.update(secondMapping, false);
        System.assertEquals(false, updateResult.isSuccess());
    }
}
