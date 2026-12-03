/**
 *   @name: LongTermPolicyLifecycleTest
 *   @version: 1.0
 *   @creation date: 27/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida la vida de una poliza de largo plazo junto con el resto del motor: el
 *                 año siguiente se prepara sobre el plan que deja un cambio de frecuencia y con la
 *                 prima nueva tras un cambio de prima; el pago de la aseguradora de una cuota
 *                 preparada la encuentra por su numero dentro del año y su vencimiento, sin que
 *                 compita la cuota con el mismo numero de otro año, y las reglas la concilian como
 *                 coincidencia exacta aunque el importe no sea igual; los casos que no pueden recibir cuotas se
 *                 registran; y un lote del tamaño del proceso diario cabe en los limites.
 */
@IsTest
private class LongTermPolicyLifecycleTest {
	private static final Date TODAY = Date.newInstance(2026, 11, 20);
	private static final Date START = Date.newInstance(2025, 12, 16);
	private static final Date ANNIVERSARY = Date.newInstance(2026, 12, 16);

	@TestSetup
	static void setupData() {
		CollectionsTestDataFactory.createInsuredAccount();
	}

	@IsTest
	static void afterAFrequencyChangeTheNextYearGoesToTheReplacementPlan() {
		Date start = Date.today().addYears(-1).addDays(20);
		InsurancePolicy policy = createPolicy('VLP-L-001', 'Mensual', start);
		collectFirst(policy.Id, 6);

		policy.PremiumFrequency = 'Trimestral';
		update policy;
		PaymentPlan__c replacement = [
			SELECT Id, premiumFrequency__c
			FROM PaymentPlan__c
			WHERE insurancePolicy__c = :policy.Id AND planStatus__c = 'Activo'
		];
		Assert.areEqual('Trimestral', replacement.premiumFrequency__c);

		Test.startTest();
		Integer prepared = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			Date.today()
		);
		Test.stopTest();

		Assert.areEqual(1, prepared);
		Date anniversary = start.addYears(1);
		List<PaymentPlanInstallment__c> added = installmentsFrom(
			policy.Id,
			anniversary
		);
		Assert.areEqual(
			4,
			added.size(),
			'El año nuevo sale con la frecuencia nueva'
		);
		for (Integer i = 0; i < added.size(); i++) {
			Assert.areEqual(
				replacement.Id,
				added[i].paymentPlan__c,
				'Va al plan de reemplazo'
			);
			Assert.areEqual(anniversary.addMonths(3 * i), added[i].dueDate__c);
			Assert.areEqual(300, added[i].expectedAmount__c);
			Assert.areEqual(i + 1, added[i].carrierInstallmentNumber__c);
		}
		Assert.areEqual(
			0,
			[
				SELECT COUNT()
				FROM PaymentPlanInstallment__c
				WHERE
					paymentPlan__r.insurancePolicy__c = :policy.Id
					AND paymentPlan__r.planStatus__c = 'Reemplazado'
					AND dueDate__c >= :anniversary
			],
			'El plan reemplazado no recibe nada'
		);
	}

	@IsTest
	static void afterAPremiumChangeTheNextYearUsesTheNewPremium() {
		InsurancePolicy policy = createPolicy('VLP-L-002', 'Mensual', START);
		collectFirst(policy.Id, 6);

		policy.PremiumAmount = 2400;
		update policy;
		Assert.isTrue(
			[SELECT planPremiumMismatch__c FROM InsurancePolicy WHERE Id = :policy.Id]
			.planPremiumMismatch__c,
			'Con cobros, el plan no se toca y se marca la prima desalineada'
		);

		Test.startTest();
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		List<PaymentPlanInstallment__c> added = installmentsFrom(
			policy.Id,
			ANNIVERSARY
		);
		Assert.areEqual(12, added.size());
		Assert.areEqual(
			200,
			added[0].expectedAmount__c,
			'El año nuevo cobra la prima nueva'
		);
		Assert.areEqual(
			6,
			[
				SELECT COUNT()
				FROM PaymentPlanInstallment__c
				WHERE
					paymentPlan__r.insurancePolicy__c = :policy.Id
					AND dueDate__c < :ANNIVERSARY
					AND installmentStatus__c = 'Pendiente'
					AND expectedAmount__c = 100
			],
			'Las cuotas abiertas del año en curso no cambian'
		);
	}

	@IsTest
	static void theCarrierPaymentFindsThePreparedInstallmentOfItsYear() {
		InsurancePolicy policy = createPolicy('VLP-L-003', 'Mensual', START);
		PaymentPlanInstallment__c prepared = prepareAndPickThirdOfNextYear(
			policy.Id
		);
		// La cuota 3 del primer año sigue abierta y tiene el mismo numero de la aseguradora.
		PaymentPlanInstallment__c sameNumberOtherYear = [
			SELECT Id
			FROM PaymentPlanInstallment__c
			WHERE
				paymentPlan__r.insurancePolicy__c = :policy.Id
				AND dueDate__c = :START.addMonths(2)
		];
		update new PaymentPlanInstallment__c(
			Id = sameNumberOtherYear.Id,
			carrierInstallmentNumber__c = 3,
			installmentStatus__c = 'Vencido'
		);
		InboundInsurancePayment__c payment = carrierPayment(policy, null, null);

		Test.startTest();
		System.enqueueJob(
			new InboundInstallmentCandidateQueueable(new Set<Id>{ payment.Id })
		);
		Test.stopTest();

		InboundInsurancePayment__c result = [
			SELECT candidateInstallment__c, installmentMatchReason__c
			FROM InboundInsurancePayment__c
			WHERE Id = :payment.Id
		];
		Assert.areEqual(
			prepared.Id,
			result.candidateInstallment__c,
			'La cuota 3 del año del vencimiento, no la 3 del año anterior'
		);
		Assert.areEqual('UNICO_GANADOR', result.installmentMatchReason__c);
		PaymentPlanInstallment__c corrected = [
			SELECT expectedAmount__c, isEstimated__c
			FROM PaymentPlanInstallment__c
			WHERE Id = :prepared.Id
		];
		Assert.areEqual(
			104.37,
			corrected.expectedAmount__c,
			'La cuota estimada toma el importe del recibo de la aseguradora'
		);
		Assert.isFalse(corrected.isEstimated__c);
		Assert.areEqual(
			100,
			[
				SELECT expectedAmount__c
				FROM PaymentPlanInstallment__c
				WHERE Id = :sameNumberOtherYear.Id
			]
			.expectedAmount__c,
			'La cuota del otro año no se toca'
		);
	}

	@IsTest
	static void thePaymentOfAPreparedInstallmentReconcilesExactlyWithAnotherAmount() {
		InsurancePolicy policy = createPolicy('VLP-L-007', 'Mensual', START);
		PaymentPlanInstallment__c prepared = prepareAndPickThirdOfNextYear(
			policy.Id
		);
		InboundInsurancePayment__c payment = carrierPayment(
			policy,
			prepared.Id,
			'UNICO_GANADOR'
		);

		Test.startTest();
		System.enqueueJob(
			new InboundReconciliationRulesQueueable(new Set<Id>{ payment.Id })
		);
		Test.stopTest();

		InboundInsurancePayment__c result = [
			SELECT reconciliationMethod__c, reconciliationResult__c
			FROM InboundInsurancePayment__c
			WHERE Id = :payment.Id
		];
		Assert.areEqual(
			'EXACT_POLICY_AND_SEQUENCE',
			result.reconciliationMethod__c
		);
		Assert.areEqual(
			'Match Exacto',
			result.reconciliationResult__c,
			'Numero y vencimiento bastan aunque el importe de la estimacion no sea el real'
		);
	}

	@IsTest
	static void aFrequencyWithoutYearlyInstallmentsIsLoggedOnce() {
		InsurancePolicy policy = createPolicy('VLP-L-004', 'Quincenal', START);
		Date firstDayInWindow = ANNIVERSARY.addDays(
			-LongTermPolicyInstallmentService.LEAD_DAYS
		);

		Test.startTest();
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			firstDayInWindow
		);
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		Assert.areEqual(0, installmentsFrom(policy.Id, ANNIVERSARY).size());
		Assert.areEqual(
			1,
			countLogs(policy.Id, CobranzaLog.EVENT_LONG_TERM_YEAR_SKIPPED)
		);
	}

	@IsTest
	static void aSuspendedPlanReceivesNothing() {
		InsurancePolicy policy = createPolicy('VLP-L-005', 'Mensual', START);
		PaymentPlan__c plan = [
			SELECT Id
			FROM PaymentPlan__c
			WHERE insurancePolicy__c = :policy.Id
		];
		update new PaymentPlan__c(Id = plan.Id, planStatus__c = 'Suspendido');

		Test.startTest();
		Integer prepared = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			ANNIVERSARY
		);
		Test.stopTest();

		Assert.areEqual(0, prepared);
		Assert.areEqual(0, installmentsFrom(policy.Id, ANNIVERSARY).size());
		Assert.areEqual(
			1,
			countLogs(policy.Id, CobranzaLog.EVENT_LONG_TERM_YEAR_SKIPPED),
			'El dia del aniversario queda constancia de que no tiene plan en curso'
		);
	}

	@IsTest
	static void whenTheCollectionResumesTheNextAnniversaryGetsItsInstallments() {
		InsurancePolicy policy = createPolicy('VLP-L-008', 'Mensual', START);
		update new InsurancePolicy(
			Id = policy.Id,
			carrierPolicyStatusRaw__c = 'Vigor Prorrogado'
		);
		Integer whileStopped = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		update new InsurancePolicy(
			Id = policy.Id,
			carrierPolicyStatusRaw__c = 'En Vigor'
		);

		Test.startTest();
		Integer afterResuming = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		Assert.areEqual(
			0,
			whileStopped,
			'Con el cobro detenido no se crean cuotas'
		);
		Assert.areEqual(1, afterResuming, 'De vuelta En Vigor, el proceso retoma');
		Assert.areEqual(12, installmentsFrom(policy.Id, ANNIVERSARY).size());
	}

	@IsTest
	static void aCancelledPolicyReceivesNothing() {
		InsurancePolicy policy = createPolicy('VLP-L-006', 'Mensual', START);
		policy.Status = 'Cancelado';
		update policy;

		Test.startTest();
		Integer prepared = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		Assert.areEqual(0, prepared);
		Assert.areEqual(0, installmentsFrom(policy.Id, ANNIVERSARY).size());
	}

	@IsTest
	static void aFullBatchFitsWithinTheLimits() {
		Integer size = LongTermPolicyInstallmentBatch.BATCH_SIZE;
		List<InsurancePolicy> policies = new List<InsurancePolicy>();
		for (Integer i = 0; i < size; i++) {
			policies.add(buildPolicy('VLP-L-BULK-' + i, 'Mensual', START));
		}
		insert policies;
		Set<Id> ids = new Map<Id, InsurancePolicy>(policies).keySet();

		Test.startTest();
		Integer prepared = LongTermPolicyInstallmentService.prepareUpcomingYears(
			ids,
			TODAY
		);
		Integer queries = Limits.getQueries();
		Integer dml = Limits.getDmlStatements();
		Test.stopTest();

		Assert.areEqual(size, prepared);
		Assert.areEqual(
			size * 12,
			[
				SELECT COUNT()
				FROM PaymentPlanInstallment__c
				WHERE
					paymentPlan__r.insurancePolicy__c IN :ids
					AND dueDate__c >= :ANNIVERSARY
			]
		);
		Assert.isTrue(
			queries <= Limits.getLimitQueries() / 2,
			'Un lote completo debe dejar margen de consultas; usó ' + queries
		);
		Assert.isTrue(
			dml <= Limits.getLimitDmlStatements() / 2,
			'Un lote completo debe dejar margen de DML; usó ' + dml
		);
	}

	/** Prepara el año siguiente y devuelve su tercera cuota (vence el 16/02/2027). */
	private static PaymentPlanInstallment__c prepareAndPickThirdOfNextYear(
		Id policyId
	) {
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policyId },
			TODAY
		);
		Date thirdDue = ANNIVERSARY.addMonths(2);
		return [
			SELECT Id, carrierInstallmentNumber__c
			FROM PaymentPlanInstallment__c
			WHERE
				paymentPlan__r.insurancePolicy__c = :policyId
				AND dueDate__c = :thirdDue
		];
	}

	/** Pago «3/12» de la aseguradora por un importe distinto del estimado (100). */
	private static InboundInsurancePayment__c carrierPayment(
		InsurancePolicy policy,
		Id candidateInstallmentId,
		String installmentMatchReason
	) {
		Date thirdDue = ANNIVERSARY.addMonths(2);
		InboundInsurancePayment__c payment = new InboundInsurancePayment__c(
			externalPaymentId__c = 'SMNYL_TEST_' + policy.Name,
			inboundStatus__c = 'Normalizado',
			sourceAmount__c = 104.37,
			sourcePaymentDate__c = thirdDue,
			sourcePolicyNumber__c = policy.Name,
			sourceSystem__c = 'MuleSoft',
			receivedAt__c = System.now(),
			parsedAt__c = System.now(),
			candidatePolicy__c = policy.Id,
			candidateInstallment__c = candidateInstallmentId,
			installmentMatchReason__c = installmentMatchReason,
			sourceInstallmentNumber__c = '3/12',
			sourceDueDate__c = thirdDue
		);
		insert payment;
		return payment;
	}

	private static InsurancePolicy createPolicy(
		String name,
		String frequency,
		Date start
	) {
		InsurancePolicy policy = buildPolicy(name, frequency, start);
		insert policy;
		return [
			SELECT Id, Name, PremiumAmount, PremiumFrequency, Status
			FROM InsurancePolicy
			WHERE Id = :policy.Id
		];
	}

	private static InsurancePolicy buildPolicy(
		String name,
		String frequency,
		Date start
	) {
		return new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = name,
			PolicyName = name,
			NameInsuredId = CollectionsTestDataFactory.getDefaultInsuredAccountId(),
			Status = 'Vigente',
			EffectiveDate = PolicyStatusService.mexicoMidnight(start),
			ExpirationDate = PolicyStatusService.mexicoMidnight(start.addYears(60)),
			premiumPaymentEndDate__c = start.addYears(10),
			PremiumAmount = 1200,
			PremiumFrequency = frequency,
			PaymentDueDate = PolicyStatusService.mexicoMidnight(start)
		);
	}

	/** Da por cobradas las primeras cuotas del plan inicial. */
	private static void collectFirst(Id policyId, Integer count) {
		List<PaymentPlanInstallment__c> installments = [
			SELECT Id
			FROM PaymentPlanInstallment__c
			WHERE paymentPlan__r.insurancePolicy__c = :policyId
			ORDER BY dueDate__c ASC
			LIMIT :count
		];
		for (PaymentPlanInstallment__c installment : installments) {
			installment.installmentStatus__c = 'Conciliado';
		}
		update installments;
	}

	private static List<PaymentPlanInstallment__c> installmentsFrom(
		Id policyId,
		Date fromDay
	) {
		return [
			SELECT
				paymentPlan__c,
				dueDate__c,
				expectedAmount__c,
				carrierInstallmentNumber__c,
				installmentStatus__c
			FROM PaymentPlanInstallment__c
			WHERE
				paymentPlan__r.insurancePolicy__c = :policyId
				AND dueDate__c >= :fromDay
				AND installmentStatus__c != 'Cancelado'
			ORDER BY dueDate__c ASC
		];
	}

	private static Integer countLogs(Id policyId, String eventCode) {
		return [
			SELECT COUNT()
			FROM AppLog__c
			WHERE recordId__c = :policyId AND eventCode__c = :eventCode
		];
	}
}
