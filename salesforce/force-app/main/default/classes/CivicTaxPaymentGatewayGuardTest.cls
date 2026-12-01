@IsTest
private class CivicTaxPaymentGatewayGuardTest {
    @IsTest
    static void settlementIsBlockedUntilGatewayIsVerified() {
        CivicTaxPaymentService.testGatewayEnabled = false;

        Boolean serviceRejected = false;
        try {
            CivicTaxPaymentService.processPayment(null, 100.0, 'UPI', 'TXN-GATEWAY-BLOCK');
        } catch (CivicTaxPaymentService.PaymentGatewayUnavailableException ex) {
            serviceRejected = ex.getMessage().contains('verified payment gateway');
        }
        System.assertEquals(true, serviceRejected);

        Boolean legacyServiceRejected = false;
        try {
            PaymentService.recordPayment(null, 100.0, 'UPI', 'TXN-GATEWAY-BLOCK-LEGACY');
        } catch (CivicTaxPaymentService.PaymentGatewayUnavailableException ex) {
            legacyServiceRejected = ex.getMessage().contains('verified payment gateway');
        }
        System.assertEquals(true, legacyServiceRejected);
    }
}
