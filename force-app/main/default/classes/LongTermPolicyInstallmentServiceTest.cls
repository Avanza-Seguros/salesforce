/**
 *   @name: LongTermPolicyInstallmentServiceTest
 *   @version: 1.0
 *   @creation date: 26/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida que una poliza de largo plazo recibe las cuotas de su siguiente año de
 *                 poliza antes del aniversario, numeradas como la aseguradora y marcadas como
 *                 estimadas; que no duplica, que respeta el fin del pago de primas y el cobro
 *                 detenido, y que un fallo no deja un año a medias.
 */
@IsTest
private class LongTermPolicyInstallmentServiceTest {
	// Hoy en las pruebas: el aniversario del 16/12/2026 cae dentro de los 30 dias de antelacion.
	private static final Date TODAY = Date.newInstance(2026, 11, 20);
	private static final Date START = Date.newInstance(2025, 12, 16);
	private static final Date ANNIVERSARY = Date.newInstance(2026, 12, 16);

	@TestSetup
	static void setupData() {
		CollectionsTestDataFactory.createInsuredAccount();
	}

	@IsTest
	static void addsTheNextYearBeforeItsAnniversary() {
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-001',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);

		Test.startTest();
		Integer prepared = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		Assert.areEqual(1, prepared);
		List<PaymentPlanInstallment__c> added = installmentsFrom(
			policy.Id,
			ANNIVERSARY
		);
		Assert.areEqual(12, added.size(), 'Un año mensual son 12 cuotas');
		for (Integer i = 0; i < added.size(); i++) {
			PaymentPlanInstallment__c installment = added[i];
			Assert.areEqual(ANNIVERSARY.addMonths(i), installment.dueDate__c);
			Assert.areEqual(ANNIVERSARY.addMonths(i), installment.periodStartDate__c);
			Assert.areEqual(
				ANNIVERSARY.addMonths(i + 1).addDays(-1),
				installment.periodEndDate__c
			);
			Assert.areEqual(100, installment.expectedAmount__c);
			Assert.areEqual(
				13 + i,
				installment.sequenceNumber__c,
				'Sigue la secuencia del plan'
			);
			Assert.areEqual(
				1 + i,
				installment.carrierInstallmentNumber__c,
				'Numero dentro del año, como el n/12 de la aseguradora'
			);
			Assert.isTrue(installment.isEstimated__c);
			Assert.areEqual('Pendiente', installment.installmentStatus__c);
		}

		PaymentPlan__c plan = planOf(policy.Id);
		Assert.areEqual(24, plan.installmentCount__c);
		Assert.areEqual(1200, plan.expectedTotalAmount__c);
		Assert.areEqual(
			1,
			countLogs(policy.Id, CobranzaLog.EVENT_LONG_TERM_YEAR_PREPARED)
		);
	}

	@IsTest
	static void runningTwiceDoesNotDuplicate() {
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-002',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);

		Test.startTest();
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Integer second = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY.addDays(1)
		);
		Test.stopTest();

		Assert.areEqual(0, second);
		Assert.areEqual(24, installmentsFrom(policy.Id, START).size());
	}

	@IsTest
	static void aYearThatAlreadyHasAReceiptIsNotTouched() {
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-003',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);
		PaymentPlan__c plan = planOf(policy.Id);
		insert new PaymentPlanInstallment__c(
			paymentPlan__c = plan.Id,
			sequenceNumber__c = 13,
			dueDate__c = ANNIVERSARY,
			expectedAmount__c = 105,
			carrierReceiptNumber__c = '18926871',
			installmentStatus__c = 'Pendiente'
		);

		Test.startTest();
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		List<PaymentPlanInstallment__c> year = installmentsFrom(
			policy.Id,
			ANNIVERSARY
		);
		Assert.areEqual(
			1,
			year.size(),
			'El recibo de la aseguradora manda: no se añade nada'
		);
		Assert.areEqual('18926871', year[0].carrierReceiptNumber__c);
	}

	@IsTest
	static void noInstallmentDueOnOrAfterThePremiumPaymentEnd() {
		InsurancePolicy endsOnAnniversary = createLongTermPolicy(
			'VLP-004A',
			'Mensual',
			START,
			ANNIVERSARY
		);
		InsurancePolicy endsMidYear = createLongTermPolicy(
			'VLP-004B',
			'Mensual',
			START,
			Date.newInstance(2027, 3, 16)
		);

		Test.startTest();
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ endsOnAnniversary.Id, endsMidYear.Id },
			TODAY
		);
		Test.stopTest();

		Assert.areEqual(
			0,
			installmentsFrom(endsOnAnniversary.Id, ANNIVERSARY).size()
		);
		List<PaymentPlanInstallment__c> partial = installmentsFrom(
			endsMidYear.Id,
			ANNIVERSARY
		);
		Assert.areEqual(3, partial.size(), 'Diciembre, enero y febrero');
		Assert.areEqual(Date.newInstance(2027, 2, 16), partial[2].dueDate__c);
	}

	@IsTest
	static void anAnniversaryBeyondTheLeadDaysWaits() {
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-005',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);

		Test.startTest();
		Integer prepared = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			ANNIVERSARY.addDays(-LongTermPolicyInstallmentService.LEAD_DAYS - 1)
		);
		Test.stopTest();

		Assert.areEqual(0, prepared);
		Assert.areEqual(0, installmentsFrom(policy.Id, ANNIVERSARY).size());
	}

	@IsTest
	static void theYearInCourseWithoutInstallmentsIsCompleted() {
		Date start = Date.newInstance(2024, 11, 5);
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-006',
			'Anual',
			start,
			Date.newInstance(2034, 11, 5)
		);

		Test.startTest();
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		List<PaymentPlanInstallment__c> all = installmentsFrom(policy.Id, start);
		Assert.areEqual(
			2,
			all.size(),
			'El primer año del plan inicial y el año en curso'
		);
		Assert.areEqual(start, all[0].dueDate__c);
		Assert.areEqual(
			Date.newInstance(2026, 11, 5),
			all[1].dueDate__c,
			'Solo el año en curso: el de 2025, que ya paso, no se rellena'
		);
		Assert.areEqual(1200, all[1].expectedAmount__c);
	}

	@IsTest
	static void usesTheCurrentPaymentFrequency() {
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-007',
			'Trimestral',
			START,
			Date.newInstance(2035, 12, 16)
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
		Assert.areEqual(4, added.size());
		Assert.areEqual(300, added[0].expectedAmount__c);
		Assert.areEqual(Date.newInstance(2027, 3, 16), added[1].dueDate__c);
		Assert.areEqual(4, added[3].carrierInstallmentNumber__c);
	}

	@IsTest
	static void aStoppedCollectionGetsNoNewInstallments() {
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-008',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);
		policy.carrierPolicyStatusRaw__c = 'Vigor Prorrogado';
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
	static void anAnnualPolicyIsNotTouched() {
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-009',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);
		policy.premiumPaymentEndDate__c = null;
		update policy;

		Test.startTest();
		Integer prepared = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		Assert.areEqual(0, prepared);
		Assert.areEqual(12, installmentsFrom(policy.Id, START).size());
	}

	@IsTest
	static void aCompletedPlanReceivesTheYearAndIsActiveAgain() {
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-010',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);
		List<PaymentPlanInstallment__c> firstYear = installmentsFrom(
			policy.Id,
			START
		);
		for (PaymentPlanInstallment__c installment : firstYear) {
			installment.installmentStatus__c = 'Conciliado';
		}
		update firstYear;
		Assert.areEqual('Completado', planOf(policy.Id).planStatus__c);

		Test.startTest();
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		Assert.areEqual('Activo', planOf(policy.Id).planStatus__c);
		Assert.areEqual(12, installmentsFrom(policy.Id, ANNIVERSARY).size());
	}

	@IsTest
	static void aFailureLeavesNoHalfYearAndTheOthersGoOn() {
		InsurancePolicy failing = createLongTermPolicy(
			'VLP-011A',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);
		InsurancePolicy healthy = createLongTermPolicy(
			'VLP-011B',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);
		LongTermPolicyInstallmentService.failForTest = new Set<Id>{ failing.Id };

		Test.startTest();
		Integer prepared = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ failing.Id, healthy.Id },
			TODAY
		);
		Test.stopTest();

		Assert.areEqual(1, prepared);
		Assert.areEqual(
			0,
			installmentsFrom(failing.Id, ANNIVERSARY).size(),
			'Ningun año a medias'
		);
		Assert.areEqual(12, planOf(failing.Id).installmentCount__c);
		Assert.areEqual(
			1,
			countLogs(failing.Id, CobranzaLog.EVENT_LONG_TERM_YEAR_FAILED)
		);
		Assert.areEqual(12, installmentsFrom(healthy.Id, ANNIVERSARY).size());
	}

	@IsTest
	static void aPolicyWithTwoActivePlansIsSkippedAndLoggedOnce() {
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-012',
			'Mensual',
			START,
			Date.newInstance(2035, 12, 16)
		);
		insert new PaymentPlan__c(
			insurancePolicy__c = policy.Id,
			planStatus__c = 'Activo',
			premiumFrequency__c = 'Mensual',
			expectedTotalAmount__c = 1200
		);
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
			firstDayInWindow.addDays(1)
		);
		Test.stopTest();

		Assert.areEqual(0, installmentsFrom(policy.Id, ANNIVERSARY).size());
		Assert.areEqual(
			1,
			countLogs(policy.Id, CobranzaLog.EVENT_LONG_TERM_YEAR_SKIPPED),
			'El aviso sale el dia en que el año entra en plazo, no todos los dias'
		);
	}

	@IsTest
	static void aLeapDayStartFallsOnTheTwentyEighthAndBackOnTheTwentyNinth() {
		InsurancePolicy policy = new InsurancePolicy(
			Moneda__c = 'MXN',
			EffectiveDate = PolicyStatusService.mexicoMidnight(
				Date.newInstance(2024, 2, 29)
			),
			ExpirationDate = PolicyStatusService.mexicoMidnight(
				Date.newInstance(2060, 2, 29)
			),
			premiumPaymentEndDate__c = Date.newInstance(2040, 2, 29)
		);

		Assert.areEqual(
			new List<Date>{ Date.newInstance(2027, 2, 28) },
			LongTermPolicyInstallmentService.candidateYearStarts(
				policy,
				Date.newInstance(2027, 2, 10)
			),
			'En un año no bisiesto el aniversario es el 28'
		);
		Assert.areEqual(
			new List<Date>{ Date.newInstance(2028, 2, 29) },
			LongTermPolicyInstallmentService.candidateYearStarts(
				policy,
				Date.newInstance(2028, 2, 10)
			),
			'Cada aniversario se calcula desde el inicio: en un bisiesto vuelve al 29'
		);
	}

	@IsTest
	static void aYearThatStartedLongAgoIsNotFilledIn() {
		Date start = Date.newInstance(2024, 9, 20);
		InsurancePolicy policy = createLongTermPolicy(
			'VLP-013',
			'Anual',
			start,
			Date.newInstance(2034, 9, 20)
		);

		Test.startTest();
		Integer prepared = LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Set<Id>{ policy.Id },
			TODAY
		);
		Test.stopTest();

		Assert.areEqual(0, prepared, 'El año en curso empezó hace dos meses');
		Assert.areEqual(1, installmentsFrom(policy.Id, start).size());
	}

	private static InsurancePolicy createLongTermPolicy(
		String name,
		String frequency,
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
			PremiumFrequency = frequency,
			PaymentDueDate = PolicyStatusService.mexicoMidnight(start)
		);
		insert policy;
		return policy;
	}

	private static PaymentPlan__c planOf(Id policyId) {
		return [
			SELECT Id, planStatus__c, installmentCount__c, expectedTotalAmount__c
			FROM PaymentPlan__c
			WHERE insurancePolicy__c = :policyId
			ORDER BY CreatedDate ASC
			LIMIT 1
		];
	}

	private static List<PaymentPlanInstallment__c> installmentsFrom(
		Id policyId,
		Date fromDay
	) {
		return [
			SELECT
				dueDate__c,
				periodStartDate__c,
				periodEndDate__c,
				expectedAmount__c,
				sequenceNumber__c,
				carrierInstallmentNumber__c,
				carrierReceiptNumber__c,
				isEstimated__c,
				installmentStatus__c
			FROM PaymentPlanInstallment__c
			WHERE
				paymentPlan__r.insurancePolicy__c = :policyId
				AND dueDate__c >= :fromDay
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
