/**
 *   @name: EstimatedInstallmentAdoptionServiceTest
 *   @version: 1.0
 *   @creation date: 28/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida que una cuota estimada toma el recibo, el importe y el vencimiento del
 *                 primer recibo de la aseguradora ligado a ella (emitido o cobrado) y deja de ser
 *                 estimada; que con eso el cobro cuadra con la cuota; que una cuota normal, un
 *                 recibo ligado solo por importe, una devolucion o un recibo que ya esta en otra
 *                 cuota no cambian nada; que el plan pone al dia su importe; y que un fallo queda
 *                 registrado sin detener a las demas.
 */
@IsTest
private class EstimatedInstallmentAdoptionServiceTest {
	private static final Date TODAY = Date.newInstance(2026, 11, 20);
	private static final Date START = Date.newInstance(2025, 12, 16);
	private static final Date ANNIVERSARY = Date.newInstance(2026, 12, 16);

	@TestSetup
	static void setupData() {
		CollectionsTestDataFactory.createInsuredAccount();
	}

	@IsTest
	static void theScheduledReceiptCorrectsTheEstimatedInstallment() {
		InsurancePolicy policy = longTermPolicy('VEA-001');
		PaymentPlanInstallment__c estimated = firstOfNextYear(policy.Id);
		InboundInsurancePayment__c scheduled = payment(
			policy,
			'Pendiente de Pago',
			'18926871',
			'1/12',
			ANNIVERSARY.addDays(2),
			95.40
		);

		Test.startTest();
		System.enqueueJob(
			new InboundInstallmentCandidateQueueable(new Set<Id>{ scheduled.Id })
		);
		Test.stopTest();

		PaymentPlanInstallment__c after = reload(estimated.Id);
		Assert.areEqual('18926871', after.carrierReceiptNumber__c);
		Assert.areEqual(95.40, after.expectedAmount__c);
		Assert.areEqual(
			ANNIVERSARY.addDays(2),
			after.dueDate__c,
			'Manda el vencimiento de la aseguradora'
		);
		Assert.isFalse(after.isEstimated__c);
		Assert.areEqual('Pendiente', after.installmentStatus__c);
		InboundInsurancePayment__c stillScheduled = [
			SELECT
				inboundStatus__c,
				candidateInstallment__c,
				scheduledChargeMismatch__c
			FROM InboundInsurancePayment__c
			WHERE Id = :scheduled.Id
		];
		Assert.areEqual(
			'Pendiente de Pago',
			stillScheduled.inboundStatus__c,
			'Un cobro programado no se concilia'
		);
		Assert.areEqual(estimated.Id, stillScheduled.candidateInstallment__c);
		Assert.isTrue(
			String.isBlank(stillScheduled.scheduledChargeMismatch__c),
			'Ya no hay diferencia entre lo que emitio la aseguradora y la cuota'
		);
		Assert.areEqual(
			1,
			countLogs(scheduled.Id, CobranzaLog.EVENT_ESTIMATED_INSTALLMENT_ADOPTED)
		);
	}

	@IsTest
	static void aPaidReceiptCorrectsTheInstallmentSoThePaymentCoversItFully() {
		InsurancePolicy policy = longTermPolicy('VEA-002');
		PaymentPlanInstallment__c estimated = firstOfNextYear(policy.Id);
		InboundInsurancePayment__c paid = payment(
			policy,
			'Normalizado',
			'18926872',
			'1/12',
			ANNIVERSARY,
			92.10
		);

		Test.startTest();
		System.enqueueJob(
			new InboundInstallmentCandidateQueueable(new Set<Id>{ paid.Id })
		);
		Test.stopTest();

		PaymentPlanInstallment__c after = reload(estimated.Id);
		Assert.areEqual(
			92.10,
			after.expectedAmount__c,
			'El cobro de 92,10 cubre la cuota completa'
		);
		Assert.isFalse(after.isEstimated__c);
		Assert.areEqual('18926872', after.carrierReceiptNumber__c);
	}

	@IsTest
	static void aNormalInstallmentKeepsItsAmount() {
		InsurancePolicy policy = longTermPolicy('VEA-003');
		PaymentPlanInstallment__c normal = [
			SELECT Id, expectedAmount__c, dueDate__c
			FROM PaymentPlanInstallment__c
			WHERE
				paymentPlan__r.insurancePolicy__c = :policy.Id
				AND isEstimated__c = FALSE
			ORDER BY dueDate__c DESC
			LIMIT 1
		];
		InboundInsurancePayment__c paid = payment(
			policy,
			'Normalizado',
			'999',
			null,
			normal.dueDate__c,
			70
		);

		Set<Id> adopted = EstimatedInstallmentAdoptionService.adoptCarrierReceipts(
			new List<InboundInsurancePayment__c>{ paid },
			new Map<Id, Id>{ paid.Id => normal.Id }
		);

		Assert.isTrue(adopted.isEmpty());
		PaymentPlanInstallment__c after = reload(normal.Id);
		Assert.areEqual(
			normal.expectedAmount__c,
			after.expectedAmount__c,
			'Sigue las reglas de siempre'
		);
		Assert.isNull(after.carrierReceiptNumber__c);
	}

	@IsTest
	static void aReceiptLinkedOnlyByAmountDoesNotRewriteTheInstallment() {
		InsurancePolicy policy = longTermPolicy('VEA-004');
		PaymentPlanInstallment__c estimated = firstOfNextYear(policy.Id);
		InboundInsurancePayment__c weak = payment(
			policy,
			'Normalizado',
			'555',
			'7/12',
			ANNIVERSARY.addDays(5),
			100
		);

		Set<Id> adopted = EstimatedInstallmentAdoptionService.adoptCarrierReceipts(
			new List<InboundInsurancePayment__c>{ weak },
			new Map<Id, Id>{ weak.Id => estimated.Id }
		);

		Assert.isTrue(
			adopted.isEmpty(),
			'Ni el numero ni el vencimiento son los de la cuota'
		);
		Assert.isTrue(reload(estimated.Id).isEstimated__c);
	}

	@IsTest
	static void aRefundOrAReceiptAlreadyInThePlanChangesNothing() {
		InsurancePolicy policy = longTermPolicy('VEA-005');
		PaymentPlanInstallment__c estimated = firstOfNextYear(policy.Id);
		PaymentPlanInstallment__c withReceipt = [
			SELECT Id
			FROM PaymentPlanInstallment__c
			WHERE
				paymentPlan__r.insurancePolicy__c = :policy.Id
				AND isEstimated__c = FALSE
			LIMIT 1
		];
		update new PaymentPlanInstallment__c(
			Id = withReceipt.Id,
			carrierReceiptNumber__c = '777'
		);
		InboundInsurancePayment__c refund = payment(
			policy,
			'Normalizado',
			'778',
			'1/12',
			ANNIVERSARY,
			-100
		);
		InboundInsurancePayment__c repeated = payment(
			policy,
			'Normalizado',
			'777',
			'1/12',
			ANNIVERSARY,
			98
		);

		Set<Id> adopted = EstimatedInstallmentAdoptionService.adoptCarrierReceipts(
			new List<InboundInsurancePayment__c>{ refund, repeated },
			new Map<Id, Id>{ refund.Id => estimated.Id, repeated.Id => estimated.Id }
		);

		Assert.isTrue(adopted.isEmpty());
		PaymentPlanInstallment__c after = reload(estimated.Id);
		Assert.isTrue(after.isEstimated__c);
		Assert.areEqual(100, after.expectedAmount__c);
	}

	@IsTest
	static void theFirstReceiptWinsAndALaterOneDoesNotRewriteIt() {
		InsurancePolicy policy = longTermPolicy('VEA-006');
		PaymentPlanInstallment__c estimated = firstOfNextYear(policy.Id);
		InboundInsurancePayment__c first = payment(
			policy,
			'Pendiente de Pago',
			'111',
			'1/12',
			ANNIVERSARY,
			96
		);
		InboundInsurancePayment__c second = payment(
			policy,
			'Pendiente de Pago',
			'222',
			'1/12',
			ANNIVERSARY,
			97
		);

		EstimatedInstallmentAdoptionService.adoptCarrierReceipts(
			new List<InboundInsurancePayment__c>{ first, second },
			new Map<Id, Id>{ first.Id => estimated.Id, second.Id => estimated.Id }
		);
		InboundInsurancePayment__c later = payment(
			policy,
			'Pendiente de Pago',
			'333',
			'1/12',
			ANNIVERSARY,
			99
		);

		Test.startTest();
		System.enqueueJob(
			new InboundInstallmentCandidateQueueable(new Set<Id>{ later.Id })
		);
		Test.stopTest();

		PaymentPlanInstallment__c after = reload(estimated.Id);
		Assert.areEqual('111', after.carrierReceiptNumber__c, 'Manda el primero');
		Assert.areEqual(96, after.expectedAmount__c);
		Assert.areEqual(
			1,
			countLogs(first.Id, CobranzaLog.EVENT_ESTIMATED_INSTALLMENT_ADOPTED)
		);
		Assert.areEqual(
			0,
			countLogs(second.Id, CobranzaLog.EVENT_ESTIMATED_INSTALLMENT_ADOPTED)
		);
		Assert.areEqual(
			0,
			countLogs(later.Id, CobranzaLog.EVENT_ESTIMATED_INSTALLMENT_ADOPTED)
		);
	}

	@IsTest
	static void aLongTermPlanAmountFollowsItsLastPolicyYear() {
		InsurancePolicy policy = longTermPolicy('VEA-007');
		PaymentPlanInstallment__c estimated = firstOfNextYear(policy.Id);
		InboundInsurancePayment__c scheduled = payment(
			policy,
			'Pendiente de Pago',
			'444',
			'1/12',
			ANNIVERSARY,
			95
		);

		EstimatedInstallmentAdoptionService.adoptCarrierReceipts(
			new List<InboundInsurancePayment__c>{ scheduled },
			new Map<Id, Id>{ scheduled.Id => estimated.Id }
		);

		Assert.areEqual(
			1195,
			[
				SELECT expectedTotalAmount__c
				FROM PaymentPlan__c
				WHERE insurancePolicy__c = :policy.Id
			]
			.expectedTotalAmount__c,
			'Las 12 cuotas del año que empieza: once estimadas de 100 y la del recibo, de 95'
		);
	}

	@IsTest
	static void anAnnualPlanAmountIsTheSumOfItsLiveInstallments() {
		InsurancePolicy policy = new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = 'VEA-008',
			PolicyName = 'VEA-008',
			NameInsuredId = CollectionsTestDataFactory.getDefaultInsuredAccountId(),
			Status = 'Vigente',
			EffectiveDate = PolicyStatusService.mexicoMidnight(START),
			ExpirationDate = PolicyStatusService.mexicoMidnight(START.addYears(1)),
			PremiumAmount = 1200,
			PremiumFrequency = 'Mensual',
			PaymentDueDate = PolicyStatusService.mexicoMidnight(START)
		);
		insert policy;
		PaymentPlanInstallment__c last = [
			SELECT Id, dueDate__c
			FROM PaymentPlanInstallment__c
			WHERE paymentPlan__r.insurancePolicy__c = :policy.Id
			ORDER BY dueDate__c DESC
			LIMIT 1
		];
		update new PaymentPlanInstallment__c(Id = last.Id, isEstimated__c = true);
		InboundInsurancePayment__c paid = payment(
			policy,
			'Normalizado',
			'901',
			null,
			last.dueDate__c,
			130
		);

		EstimatedInstallmentAdoptionService.adoptCarrierReceipts(
			new List<InboundInsurancePayment__c>{ paid },
			new Map<Id, Id>{ paid.Id => last.Id }
		);

		Assert.areEqual(
			1230,
			[
				SELECT expectedTotalAmount__c
				FROM PaymentPlan__c
				WHERE insurancePolicy__c = :policy.Id
			]
			.expectedTotalAmount__c
		);
	}

	@IsTest
	static void aFailureIsLoggedAndTheOthersAreCorrected() {
		InsurancePolicy failingPolicy = longTermPolicy('VEA-009A');
		InsurancePolicy healthyPolicy = longTermPolicy('VEA-009B');
		PaymentPlanInstallment__c failing = firstOfNextYear(failingPolicy.Id);
		PaymentPlanInstallment__c healthy = firstOfNextYear(healthyPolicy.Id);
		InboundInsurancePayment__c p1 = payment(
			failingPolicy,
			'Normalizado',
			'601',
			'1/12',
			ANNIVERSARY,
			90
		);
		InboundInsurancePayment__c p2 = payment(
			healthyPolicy,
			'Normalizado',
			'602',
			'1/12',
			ANNIVERSARY,
			91
		);
		EstimatedInstallmentAdoptionService.failForTest = new Set<Id>{ failing.Id };

		Set<Id> adopted = EstimatedInstallmentAdoptionService.adoptCarrierReceipts(
			new List<InboundInsurancePayment__c>{ p1, p2 },
			new Map<Id, Id>{ p1.Id => failing.Id, p2.Id => healthy.Id }
		);

		Assert.areEqual(new Set<Id>{ healthy.Id }, adopted);
		Assert.isTrue(reload(failing.Id).isEstimated__c, 'Sigue con su estimacion');
		Assert.areEqual(91, reload(healthy.Id).expectedAmount__c);
		Assert.areEqual(
			1,
			countLogs(p1.Id, CobranzaLog.EVENT_ESTIMATED_INSTALLMENT_ADOPTION_FAILED)
		);
	}

	@IsTest
	static void afterTakingTheReceiptTheCollectionReconcilesTheInstallmentFully() {
		InsurancePolicy corrected = longTermPolicy('VEA-010A');
		InsurancePolicy notCorrected = longTermPolicy('VEA-010B');
		PaymentPlanInstallment__c adopted = firstOfNextYear(corrected.Id);
		PaymentPlanInstallment__c stillEstimated = firstOfNextYear(notCorrected.Id);
		InboundInsurancePayment__c paid = payment(
			corrected,
			'Normalizado',
			'701',
			'1/12',
			ANNIVERSARY,
			92.10
		);
		EstimatedInstallmentAdoptionService.adoptCarrierReceipts(
			new List<InboundInsurancePayment__c>{ paid },
			new Map<Id, Id>{ paid.Id => adopted.Id }
		);

		Test.startTest();
		PolicyPaymentReceipt__c r1 = receipt(corrected.Id, adopted.Id, 92.10);
		PolicyPaymentReceipt__c r2 = receipt(
			notCorrected.Id,
			stillEstimated.Id,
			92.10
		);
		System.enqueueJob(
			new PaymentInstallmentMatchQueueable(new Set<Id>{ r1.Id, r2.Id })
		);
		Test.stopTest();

		Assert.areEqual(
			'Conciliado',
			reload(adopted.Id).installmentStatus__c,
			'Con el importe del recibo, el cobro cubre la cuota completa'
		);
		Assert.areNotEqual(
			'Conciliado',
			reload(stillEstimated.Id).installmentStatus__c,
			'Sin tomar el recibo, el mismo cobro se quedaria corto frente a la estimacion'
		);
	}

	@IsTest
	static void twoScheduledReceiptsForTheSameInstallmentAreWarnedAndTheFirstWins() {
		InsurancePolicy policy = longTermPolicy('VEA-011');
		PaymentPlanInstallment__c estimated = firstOfNextYear(policy.Id);
		InboundInsurancePayment__c first = payment(
			policy,
			'Pendiente de Pago',
			'801',
			'1/12',
			ANNIVERSARY,
			96
		);
		InboundInsurancePayment__c second = payment(
			policy,
			'Pendiente de Pago',
			'802',
			'1/12',
			ANNIVERSARY,
			96
		);

		Test.startTest();
		System.enqueueJob(
			new InboundInstallmentCandidateQueueable(
				new Set<Id>{ first.Id, second.Id }
			)
		);
		Test.stopTest();

		Assert.areEqual(
			'801',
			reload(estimated.Id).carrierReceiptNumber__c,
			'Manda el que llego primero'
		);
		Assert.isTrue(
			[
				SELECT COUNT()
				FROM AppLog__c
				WHERE eventCode__c = :CobranzaLog.EVENT_DUPLICATE_SCHEDULED_CHARGE
			] > 0,
			'Queda el aviso de recibos duplicados que ya existia'
		);
	}

	@IsTest
	static void thePremiumMismatchMarkIsReevaluatedWhenThePlanAmountChanges() {
		InsurancePolicy policy = longTermPolicy('VEA-012');
		PaymentPlanInstallment__c collected = [
			SELECT Id
			FROM PaymentPlanInstallment__c
			WHERE
				paymentPlan__r.insurancePolicy__c = :policy.Id
				AND isEstimated__c = FALSE
			ORDER BY dueDate__c ASC
			LIMIT 1
		];
		update new PaymentPlanInstallment__c(
			Id = collected.Id,
			installmentStatus__c = 'Conciliado'
		);
		update new InsurancePolicy(Id = policy.Id, PremiumAmount = 1195);
		Assert.isTrue(
			mismatch(policy.Id),
			'La prima nueva no cuadra con el plan y ya hay cobros'
		);
		PaymentPlanInstallment__c estimated = firstOfNextYear(policy.Id);
		InboundInsurancePayment__c scheduled = payment(
			policy,
			'Pendiente de Pago',
			'901',
			'1/12',
			ANNIVERSARY,
			95
		);

		Test.startTest();
		EstimatedInstallmentAdoptionService.adoptCarrierReceipts(
			new List<InboundInsurancePayment__c>{ scheduled },
			new Map<Id, Id>{ scheduled.Id => estimated.Id }
		);
		Test.stopTest();

		Assert.isFalse(
			mismatch(policy.Id),
			'El año que empieza ya cobra 1.195, la prima de la póliza: la marca se quita'
		);
	}

	private static Boolean mismatch(Id policyId) {
		return [
			SELECT planPremiumMismatch__c
			FROM InsurancePolicy
			WHERE Id = :policyId
		]
		.planPremiumMismatch__c;
	}

	private static PolicyPaymentReceipt__c receipt(
		Id policyId,
		Id installmentId,
		Decimal amount
	) {
		InboundInsurancePayment__c inbound = new InboundInsurancePayment__c(
			externalPaymentId__c = 'EXT-VEA-' + installmentId,
			inboundStatus__c = 'Conciliado',
			candidatePolicy__c = policyId,
			sourceAmount__c = amount,
			sourcePaymentDate__c = ANNIVERSARY,
			sourcePolicyNumber__c = 'POL-TEST',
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
		PolicyPaymentReceipt__c rec = new PolicyPaymentReceipt__c(
			insurancePolicy__c = policyId,
			paymentReconciliation__c = recon.Id,
			paymentPlanInstallment__c = installmentId,
			receiptAmount__c = amount,
			receiptDate__c = ANNIVERSARY,
			receiptStatus__c = 'Reconocido'
		);
		insert rec;
		return rec;
	}

	private static InsurancePolicy longTermPolicy(String name) {
		InsurancePolicy policy = new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = name,
			PolicyName = name,
			NameInsuredId = CollectionsTestDataFactory.getDefaultInsuredAccountId(),
			Status = 'Vigente',
			EffectiveDate = PolicyStatusService.mexicoMidnight(START),
			ExpirationDate = PolicyStatusService.mexicoMidnight(START.addYears(60)),
			premiumPaymentEndDate__c = START.addYears(10),
			PremiumAmount = 1200,
			PremiumFrequency = 'Mensual',
			PaymentDueDate = PolicyStatusService.mexicoMidnight(START)
		);
		insert policy;
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		return [SELECT Id, Name FROM InsurancePolicy WHERE Id = :policy.Id];
	}

	/** Primera cuota estimada del año que empieza el 16/12/2026. */
	private static PaymentPlanInstallment__c firstOfNextYear(Id policyId) {
		return [
			SELECT Id, expectedAmount__c, dueDate__c
			FROM PaymentPlanInstallment__c
			WHERE
				paymentPlan__r.insurancePolicy__c = :policyId
				AND dueDate__c = :ANNIVERSARY
				AND isEstimated__c = TRUE
		];
	}

	private static InboundInsurancePayment__c payment(
		InsurancePolicy policy,
		String status,
		String receipt,
		String installmentNumber,
		Date dueDate,
		Decimal amount
	) {
		InboundInsurancePayment__c rec = new InboundInsurancePayment__c(
			externalPaymentId__c = 'SMNYL_' + policy.Name + '_' + receipt,
			inboundStatus__c = status,
			carrierReceiptStatus__c = 'Pendiente de Pago'.equals(status)
				? 'Pendiente'
				: 'Pagado',
			sourceAmount__c = amount,
			sourcePaymentDate__c = 'Pendiente de Pago'.equals(status)
				? null
				: dueDate,
			sourcePolicyNumber__c = policy.Name,
			sourceReceiptNumber__c = receipt,
			sourceSystem__c = 'MuleSoft',
			receivedAt__c = System.now(),
			parsedAt__c = System.now(),
			candidatePolicy__c = policy.Id,
			sourceInstallmentNumber__c = installmentNumber,
			sourceDueDate__c = dueDate
		);
		insert rec;
		return rec;
	}

	private static PaymentPlanInstallment__c reload(Id installmentId) {
		return [
			SELECT
				carrierReceiptNumber__c,
				expectedAmount__c,
				dueDate__c,
				isEstimated__c,
				installmentStatus__c
			FROM PaymentPlanInstallment__c
			WHERE Id = :installmentId
		];
	}

	private static Integer countLogs(Id inboundId, String eventCode) {
		return [
			SELECT COUNT()
			FROM AppLog__c
			WHERE inboundPayment__c = :inboundId AND eventCode__c = :eventCode
		];
	}
}
