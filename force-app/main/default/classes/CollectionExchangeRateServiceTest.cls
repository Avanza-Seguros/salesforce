/**
 *   @name: CollectionExchangeRateServiceTest
 *   @version: 1.0
 *   @creation date: 03/12/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida los importes en pesos de la cobranza: el cobro guarda el tipo de su fecha de pago y no
 *                 se mueve; la cuota abierta va al tipo de hoy; la cancelada fija el tipo del día en que se
 *                 cerró y lo pierde al reabrirse; sin tipo, vacío; el relleno completa lo que faltaba.
 */
@IsTest
private class CollectionExchangeRateServiceTest {
	private static final Date FIRST_DUE = Date.newInstance(2026, 1, 15);

	@TestSetup
	static void setupData() {
		CollectionsTestDataFactory.createInsuredAccount();
	}

	@IsTest
	static void theReceiptKeepsTheRateOfItsPaymentDay() {
		addRate('UDI', Date.newInstance(2026, 1, 1), 8.90);
		addRate('UDI', Date.newInstance(2026, 1, 5), 9.00);
		Id policyId = policyIn('UDI');

		// Sábado 3 de enero: vale el último tipo publicado antes, el del 1 de enero.
		PolicyPaymentReceipt__c receipt = insertReceipt(
			policyId,
			Date.newInstance(2026, 1, 3),
			1000
		);

		receipt = reload(receipt.Id);
		Assert.areEqual(8.90, receipt.exchangeRate__c);
		Assert.areEqual(Date.newInstance(2026, 1, 1), receipt.exchangeRateDate__c);
		Assert.areEqual(8900, receipt.amountMxn__c);

		// Un tipo nuevo no lo mueve.
		addRate('UDI', Date.newInstance(2026, 1, 2), 9.50);
		update new PolicyPaymentReceipt__c(
			Id = receipt.Id,
			reversalNotes__c = 'Sin cambio de importe'
		);
		Assert.areEqual(8900, reload(receipt.Id).amountMxn__c);

		// Si cambia el importe, se recalcula con el tipo de su fecha.
		update new PolicyPaymentReceipt__c(Id = receipt.Id, receiptAmount__c = 500);
		Assert.areEqual(4750, reload(receipt.Id).amountMxn__c);
	}

	@IsTest
	static void aReceiptInPesosHasRateOne() {
		Id policyId = policyIn('MXN');

		PolicyPaymentReceipt__c receipt = reload(
			insertReceipt(policyId, Date.newInstance(2026, 1, 3), 1000).Id
		);

		Assert.areEqual(1, receipt.exchangeRate__c);
		Assert.areEqual(1000, receipt.amountMxn__c);
	}

	@IsTest
	static void aReceiptInPesosWithoutPaymentDateStillHasItsAmountInPesos() {
		Id policyId = policyIn('MXN');

		PolicyPaymentReceipt__c receipt = reload(
			insertReceipt(policyId, null, 750).Id
		);

		Assert.areEqual(1, receipt.exchangeRate__c);
		Assert.isNull(receipt.exchangeRateDate__c);
		Assert.areEqual(750, receipt.amountMxn__c);
	}

	@IsTest
	static void withoutARateTheAmountInPesosStaysBlank() {
		Id policyId = policyIn('USD');

		PolicyPaymentReceipt__c receipt = reload(
			insertReceipt(policyId, Date.newInstance(2005, 6, 1), 1000).Id
		);

		Assert.isNull(receipt.exchangeRate__c);
		Assert.isNull(receipt.amountMxn__c, 'Sin tipo, vacío y no 0');
	}

	@IsTest
	static void anOpenInstallmentGoesAtTodaysRateAndACancelledOneKeepsItsOwn() {
		addRate('UDI', Date.today(), 8.50);
		setToday(8.50);
		Id policyId = policyIn('UDI');
		List<PaymentPlanInstallment__c> installments = CollectionsTestDataFactory.getInstallmentsByPolicy(
			policyId
		);
		PaymentPlanInstallment__c cancelled = installments[0];
		PaymentPlanInstallment__c open = installments[1];

		update new PaymentPlanInstallment__c(
			Id = cancelled.Id,
			installmentStatus__c = 'Cancelado'
		);
		Assert.areEqual(8.50, installment(cancelled.Id).closedExchangeRate__c);
		Assert.areEqual(
			Date.today(),
			installment(cancelled.Id).closedExchangeRateDate__c
		);

		// Mañana el tipo de hoy es otro: la abierta lo sigue, la cancelada no.
		setToday(9.00);
		PaymentPlanInstallment__c openNow = installment(open.Id);
		Assert.areEqual(9.00, openNow.exchangeRateMxn__c);
		Assert.areEqual(
			openNow.outstandingAmount__c * 9.00,
			openNow.outstandingAmountMxn__c
		);
		Assert.areEqual(
			openNow.outstandingAmountMxn__c,
			openNow.expectedAmountMxn__c
		);
		PaymentPlanInstallment__c cancelledNow = installment(cancelled.Id);
		Assert.areEqual(8.50, cancelledNow.exchangeRateMxn__c);
		Assert.areEqual(
			cancelledNow.expectedAmount__c * 8.50,
			cancelledNow.expectedAmountMxn__c
		);

		// Reabierta, vuelve al tipo de hoy.
		update new PaymentPlanInstallment__c(
			Id = cancelled.Id,
			installmentStatus__c = 'Pendiente'
		);
		PaymentPlanInstallment__c reopened = installment(cancelled.Id);
		Assert.isNull(reopened.closedExchangeRate__c);
		Assert.areEqual(9.00, reopened.exchangeRateMxn__c);
	}

	@IsTest
	static void thePolicyAndThePlanGoAtTodaysRate() {
		setToday(8.00);
		Id policyId = policyIn('UDI');

		InsurancePolicy policy = [
			SELECT PremiumAmount, premiumAmountMxn__c
			FROM InsurancePolicy
			WHERE Id = :policyId
		];
		Assert.areEqual(policy.PremiumAmount * 8.00, policy.premiumAmountMxn__c);
		PaymentPlan__c plan = [
			SELECT expectedTotalAmount__c, expectedTotalAmountMxn__c
			FROM PaymentPlan__c
			WHERE insurancePolicy__c = :policyId
			LIMIT 1
		];
		Assert.areEqual(
			plan.expectedTotalAmount__c * 8.00,
			plan.expectedTotalAmountMxn__c
		);
	}

	@IsTest
	static void theBackfillCompletesWhatHadNoRate() {
		Id policyId = policyIn('UDI');
		PolicyPaymentReceipt__c receipt = insertReceipt(
			policyId,
			Date.newInstance(2026, 1, 3),
			1000
		);
		PaymentPlanInstallment__c cancelled = CollectionsTestDataFactory.getInstallmentsByPolicy(
			policyId
		)[0];
		update new PaymentPlanInstallment__c(
			Id = cancelled.Id,
			installmentStatus__c = 'Condonado'
		);
		Assert.isNull(reload(receipt.Id).amountMxn__c, 'Aún no había tipo');
		Assert.isNull(installment(cancelled.Id).closedExchangeRate__c);

		// Banxico publica después.
		addRate('UDI', Date.newInstance(2026, 1, 2), 8.80);
		addRate('UDI', Date.today(), 8.60);

		Test.startTest();
		Database.executeBatch(
			new ExchangeRateBackfillBatch(ExchangeRateBackfillBatch.Stage.RECEIPTS)
		);
		Database.executeBatch(
			new ExchangeRateBackfillBatch(
				ExchangeRateBackfillBatch.Stage.INSTALLMENTS
			)
		);
		Test.stopTest();

		Assert.areEqual(8800, reload(receipt.Id).amountMxn__c);
		Assert.areEqual(8.60, installment(cancelled.Id).closedExchangeRate__c);
	}

	@IsTest
	static void theBackfillDoesNothingWhenNothingIsPending() {
		Assert.isNull(ExchangeRateBackfillBatch.runIfNeeded());
	}

	@IsTest
	static void thePagosTabGetsTodaysRate() {
		setToday(8.95);

		Map<String, Object> rate = PolicyInstallmentsController.getTodayExchangeRate(
			'UDI'
		);

		Assert.areEqual(8.95, rate.get('value'));
		Assert.areEqual(Date.today(), rate.get('rateDate'));
		Assert.isTrue(
			PolicyInstallmentsController.getTodayExchangeRate('MXN').isEmpty()
		);
	}

	private static Id policyIn(String currencyCode) {
		InsurancePolicy policy = CollectionsTestDataFactory.buildCompletePolicy(
			CollectionsTestDataFactory.getDefaultInsuredAccountId(),
			'Vigente',
			'Mensual',
			1200,
			FIRST_DUE
		);
		policy.Moneda__c = currencyCode;
		insert policy;
		return policy.Id;
	}

	private static void addRate(String currencyCode, Date day, Decimal value) {
		insert new Exchange_Rate_History__c(
			CurrencyType__c = currencyCode,
			RateDate__c = day,
			RateValue__c = value,
			SeriesCode__c = currencyCode == 'UDI' ? 'SP68257' : 'SF60653',
			Source__c = 'BANXICO',
			UniqueKey__c = currencyCode + '_' + String.valueOf(day)
		);
	}

	private static void setToday(Decimal udi) {
		ExchangeRateToday__c vigente = ExchangeRateToday__c.getOrgDefaults();
		if (vigente.Id == null) {
			vigente.SetupOwnerId = UserInfo.getOrganizationId();
		}
		vigente.UDI__c = udi;
		vigente.UDIDate__c = Date.today();
		upsert vigente;
	}

	private static PolicyPaymentReceipt__c insertReceipt(
		Id policyId,
		Date paidOn,
		Decimal amount
	) {
		String uniqueId = String.valueOf(Math.abs(Crypto.getRandomInteger()));
		InboundInsurancePayment__c inbound = new InboundInsurancePayment__c(
			externalPaymentId__c = 'EXT-529-' + uniqueId,
			inboundStatus__c = 'Conciliado',
			candidatePolicy__c = policyId,
			sourceAmount__c = amount,
			sourcePaymentDate__c = paidOn,
			sourcePolicyNumber__c = 'POL-529',
			sourceSystem__c = 'MuleSoft',
			receivedAt__c = System.now()
		);
		insert inbound;
		PaymentReconciliation__c recon = new PaymentReconciliation__c(
			inboundPayment__c = inbound.Id,
			insurancePolicy__c = policyId,
			reconciliationStatus__c = 'Conciliado',
			matchMethod__c = 'Cuota exacta',
			confidenceScore__c = 95,
			candidateCount__c = 1
		);
		insert recon;
		PolicyPaymentReceipt__c receipt = new PolicyPaymentReceipt__c(
			insurancePolicy__c = policyId,
			paymentReconciliation__c = recon.Id,
			receiptStatus__c = 'Reconocido',
			receiptDate__c = paidOn,
			receiptAmount__c = amount
		);
		insert receipt;
		return receipt;
	}

	private static PolicyPaymentReceipt__c reload(Id receiptId) {
		return [
			SELECT exchangeRate__c, exchangeRateDate__c, amountMxn__c
			FROM PolicyPaymentReceipt__c
			WHERE Id = :receiptId
		];
	}

	private static PaymentPlanInstallment__c installment(Id installmentId) {
		return [
			SELECT
				expectedAmount__c,
				outstandingAmount__c,
				closedExchangeRate__c,
				closedExchangeRateDate__c,
				exchangeRateMxn__c,
				outstandingAmountMxn__c,
				expectedAmountMxn__c
			FROM PaymentPlanInstallment__c
			WHERE Id = :installmentId
		];
	}
}
