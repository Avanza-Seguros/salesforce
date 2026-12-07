/**
 *   @name: LongTermPolicyInstallmentBatchTest
 *   @version: 1.0
 *   @creation date: 26/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida el proceso diario de las polizas de largo plazo: solo toma las vigentes
 *                 con años de pago por delante, prepara las cuotas del año que empieza y se
 *                 programa con su nombre y horario.
 */
@IsTest
private class LongTermPolicyInstallmentBatchTest {
	private static final Date TODAY = Date.newInstance(2026, 11, 20);
	private static final Date START = Date.newInstance(2025, 12, 16);

	@TestSetup
	static void setupData() {
		CollectionsTestDataFactory.createInsuredAccount();
	}

	@IsTest
	static void preparesOnlyLiveLongTermPolicies() {
		InsurancePolicy longTerm = createPolicy(
			'VLP-B-001',
			Date.newInstance(2035, 12, 16)
		);
		InsurancePolicy paymentsOver = createPolicy(
			'VLP-B-002',
			Date.newInstance(2026, 6, 16)
		);
		InsurancePolicy annual = createPolicy('VLP-B-003', null);

		Test.startTest();
		Database.executeBatch(new LongTermPolicyInstallmentBatch(TODAY));
		Test.stopTest();

		Assert.areEqual(24, countInstallments(longTerm.Id));
		Assert.areEqual(
			12,
			countInstallments(paymentsOver.Id),
			'Ya no paga primas'
		);
		Assert.areEqual(
			12,
			countInstallments(annual.Id),
			'Poliza anual: nada cambia'
		);
	}

	@IsTest
	static void schedulesTheDailyJob() {
		Test.startTest();
		Id jobId = LongTermPolicyInstallmentBatch.scheduleAs(
			'Prueba cuotas anuales de largo plazo'
		);
		Test.stopTest();

		CronTrigger job = [
			SELECT CronExpression
			FROM CronTrigger
			WHERE Id = :jobId
		];
		Assert.areEqual(
			LongTermPolicyInstallmentBatch.DAILY_CRON,
			job.CronExpression
		);
	}

	@IsTest
	static void theScheduledRunPreparesWithTodaysDate() {
		Date start = PolicyStatusService.todayInMexico().addYears(-1).addDays(10);
		InsurancePolicy policy = createPolicy(
			'VLP-B-004',
			start,
			start.addYears(10)
		);

		Test.startTest();
		new LongTermPolicyInstallmentBatch().execute((SchedulableContext) null);
		Test.stopTest();

		Assert.areEqual(
			24,
			countInstallments(policy.Id),
			'El aniversario cae dentro de 10 dias: se prepara su año'
		);
	}

	private static InsurancePolicy createPolicy(
		String name,
		Date premiumPaymentEnd
	) {
		return createPolicy(name, START, premiumPaymentEnd);
	}

	private static InsurancePolicy createPolicy(
		String name,
		Date start,
		Date premiumPaymentEnd
	) {
		InsurancePolicy policy = new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = name,
			PolicyName = name,
			NameInsuredId = CollectionsTestDataFactory.getDefaultInsuredAccountId(),
			Status = 'Vigente',
			EffectiveDate = PolicyStatusService.mexicoMidnight(start),
			ExpirationDate = PolicyStatusService.mexicoMidnight(start.addYears(60)),
			premiumPaymentEndDate__c = premiumPaymentEnd,
			PremiumAmount = 1200,
			PremiumFrequency = 'Mensual',
			PaymentDueDate = PolicyStatusService.mexicoMidnight(start)
		);
		insert policy;
		return policy;
	}

	private static Integer countInstallments(Id policyId) {
		return [
			SELECT COUNT()
			FROM PaymentPlanInstallment__c
			WHERE paymentPlan__r.insurancePolicy__c = :policyId
		];
	}
}
