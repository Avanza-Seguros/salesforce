/**
 *   @name: InboundPolicyCandidateQueueableTest
 *   @version: 1.0
 *   @creation date: 07/05/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida la identificacion de poliza candidata para pagos inbound
 *                 normalizados, incluyendo match unico activo, sin match, ambiguedad
 *                 por multiples polizas activas, exclusion de polizas canceladas
 *                 y manejo de errores.
 */
@IsTest
private class InboundPolicyCandidateQueueableTest {
	@TestSetup
	static void setupData() {
		CollectionsTestDataFactory.createInsuredAccount();
	}

	@IsTest
	static void assignsUniquePolicyMatchByPolicyNumber() {
		Id accountId = CollectionsTestDataFactory.getDefaultInsuredAccountId();
		InsurancePolicy policy = new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = 'POL-CANDIDATE-001',
			PolicyName = 'Test Policy',
			NameInsuredId = accountId,
			Status = 'Inicial',
			PremiumAmount = 1000,
			PremiumFrequency = 'Mensual',
			PaymentDueDate = Date.today()
		);
		insert policy;

		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-001',
			'POL-CANDIDATE-001',
			null,
			null
		);

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.areEqual(policy.Id, inbound.candidatePolicy__c);
	}

	@IsTest
	static void leavesNullWhenNoPolicyFound() {
		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-002',
			'POL-INEXISTENTE-999',
			null,
			null
		);

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.isNull(inbound.candidatePolicy__c);
	}

	@IsTest
	static void leavesNullWhenMatchIsAmbiguous() {
		Id accountId = CollectionsTestDataFactory.getDefaultInsuredAccountId();
		insert new List<InsurancePolicy>{
			new InsurancePolicy(
				Moneda__c = 'MXN',
				Name = 'POL-AMBIGUA-001',
				PolicyName = 'Test A',
				NameInsuredId = accountId,
				Status = 'Vigente',
				PremiumAmount = 1000,
				PremiumFrequency = 'Mensual',
				PaymentDueDate = Date.today()
			),
			new InsurancePolicy(
				Moneda__c = 'MXN',
				Name = 'POL-AMBIGUA-001',
				PolicyName = 'Test B',
				NameInsuredId = accountId,
				Status = 'Inicial',
				PremiumAmount = 1000,
				PremiumFrequency = 'Mensual',
				PaymentDueDate = Date.today()
			)
		};

		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-003',
			'POL-AMBIGUA-001',
			null,
			null
		);

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.isNull(inbound.candidatePolicy__c);
	}

	@IsTest
	static void findsCancelledPolicy() {
		// Antes se ignoraba por estar cancelada y el pago moria en Sin Match, aunque
		// la poliza existiera. La aseguradora puede cobrar sobre una poliza cancelada.
		Id accountId = CollectionsTestDataFactory.getDefaultInsuredAccountId();
		InsurancePolicy cancelled = new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = 'POL-CANCELADA-001',
			PolicyName = 'Cancelled',
			NameInsuredId = accountId,
			Status = 'Cancelado'
		);
		insert cancelled;

		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-004',
			'POL-CANCELADA-001',
			null,
			null
		);

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c, policyMatchReason__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.areEqual(
			cancelled.Id,
			inbound.candidatePolicy__c,
			'Una poliza cancelada sigue siendo esa poliza.'
		);
		Assert.areEqual('UNICO_GANADOR', inbound.policyMatchReason__c);
	}

	@IsTest
	static void findsExpiredPolicy() {
		Id accountId = CollectionsTestDataFactory.getDefaultInsuredAccountId();
		InsurancePolicy expired = new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = 'POL-VENCIDA-001',
			PolicyName = 'Expired',
			NameInsuredId = accountId,
			Status = 'Vencido'
		);
		insert expired;

		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-010',
			'POL-VENCIDA-001',
			null,
			null
		);

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.areEqual(
			expired.Id,
			inbound.candidatePolicy__c,
			'Un pago tardio sobre una poliza vencida es un cobro real.'
		);
	}

	@IsTest
	static void picksTheTermThatContainsTheReceiptDate() {
		// Renovaciones: cada vigencia es una poliza propia con el mismo numero. Gana la que
		// contiene la fecha del recibo, no la que tenga mejor estado.
		Id accountId = CollectionsTestDataFactory.getDefaultInsuredAccountId();
		InsurancePolicy firstTerm = new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = 'POL-RENOV-001',
			PolicyName = 'Vigencia 2025',
			NameInsuredId = accountId,
			Status = 'Vencido',
			EffectiveDate = Datetime.newInstance(2025, 1, 1, 0, 0, 0),
			ExpirationDate = Datetime.newInstance(2025, 12, 31, 0, 0, 0)
		);
		InsurancePolicy secondTerm = new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = 'POL-RENOV-001',
			PolicyName = 'Vigencia 2026',
			NameInsuredId = accountId,
			Status = 'Vigente',
			PremiumAmount = 1000,
			PremiumFrequency = 'Mensual',
			PaymentDueDate = Date.today(),
			EffectiveDate = Datetime.newInstance(2026, 1, 1, 0, 0, 0),
			ExpirationDate = Datetime.newInstance(2026, 12, 31, 0, 0, 0)
		);
		insert new List<InsurancePolicy>{ firstTerm, secondTerm };

		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-011',
			'POL-RENOV-001',
			null,
			Date.newInstance(2025, 6, 15)
		);

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c, policyMatchReason__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.areEqual(
			firstTerm.Id,
			inbound.candidatePolicy__c,
			'El recibo vence en 2025: pertenece a la primera vigencia aunque este vencida.'
		);
		Assert.areEqual('RESUELTO_POR_VIGENCIA', inbound.policyMatchReason__c);
	}

	@IsTest
	static void leavesNullWhenDateFallsOutsideEveryTerm() {
		Id accountId = CollectionsTestDataFactory.getDefaultInsuredAccountId();
		insert new List<InsurancePolicy>{
			new InsurancePolicy(
				Moneda__c = 'MXN',
				Name = 'POL-RENOV-002',
				PolicyName = 'Vigencia 2025',
				NameInsuredId = accountId,
				Status = 'Vencido',
				EffectiveDate = Datetime.newInstance(2025, 1, 1, 0, 0, 0),
				ExpirationDate = Datetime.newInstance(2025, 12, 31, 0, 0, 0)
			),
			new InsurancePolicy(
				Moneda__c = 'MXN',
				Name = 'POL-RENOV-002',
				PolicyName = 'Vigencia 2026',
				NameInsuredId = accountId,
				Status = 'Vigente',
				PremiumAmount = 1000,
				PremiumFrequency = 'Mensual',
				PaymentDueDate = Date.today(),
				EffectiveDate = Datetime.newInstance(2026, 1, 1, 0, 0, 0),
				ExpirationDate = Datetime.newInstance(2026, 12, 31, 0, 0, 0)
			)
		};

		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-012',
			'POL-RENOV-002',
			null,
			Date.newInstance(2030, 6, 15)
		);

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c, policyMatchReason__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.isNull(
			inbound.candidatePolicy__c,
			'No se elige por descarte: atribuir el cobro al ano equivocado es peor.'
		);
		Assert.areEqual(
			'VIGENCIA_AMBIGUA',
			inbound.policyMatchReason__c,
			'Tiene que distinguirse de un Sin Match: la poliza si existe.'
		);
	}

	@IsTest
	static void marksMissingPolicyAsNoPolicy() {
		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-013',
			'POL-NO-EXISTE-999',
			null,
			null
		);

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c, policyMatchReason__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.isNull(inbound.candidatePolicy__c);
		Assert.areEqual(
			'SIN_POLIZA',
			inbound.policyMatchReason__c,
			'Sin Match recupera su significado: el numero no existe.'
		);
	}

	@IsTest
	static void leavesNullWhenNoPolicyNumber() {
		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-006',
			null,
			null,
			null
		);

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.isNull(inbound.candidatePolicy__c);
	}

	@IsTest
	static void skipsRecordsThatAreNotInNormalizedStatus() {
		InboundInsurancePayment__c inbound = new InboundInsurancePayment__c(
			externalPaymentId__c = 'EXT-PC-008',
			inboundStatus__c = 'Parseado',
			sourceAmount__c = 500,
			sourcePaymentDate__c = Date.today(),
			sourcePolicyNumber__c = 'POL-SKIP',
			sourceSystem__c = 'MuleSoft',
			receivedAt__c = System.now()
		);
		insert inbound;

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT candidatePolicy__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.isNull(inbound.candidatePolicy__c);
	}

	@IsTest
	static void setsNullCandidatesOnException() {
		Id accountId = CollectionsTestDataFactory.getDefaultInsuredAccountId();
		InsurancePolicy policy = new InsurancePolicy(
			Moneda__c = 'MXN',
			Name = 'POL-EXCEPTION-001',
			PolicyName = 'Test',
			NameInsuredId = accountId,
			Status = 'Vigente',
			PremiumAmount = 1000,
			PremiumFrequency = 'Mensual',
			PaymentDueDate = Date.today()
		);
		insert policy;

		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-009',
			'POL-EXCEPTION-001',
			null,
			null
		);

		InboundPolicyCandidateQueueable.forceFailureForTest = true;

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT inboundStatus__c, candidatePolicy__c, candidateInstallment__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.areEqual('Normalizado', inbound.inboundStatus__c);
		Assert.isNull(inbound.candidatePolicy__c);
		Assert.isNull(inbound.candidateInstallment__c);
	}

	@IsTest
	static void holdsPaymentInAnotherCurrencyForReview() {
		InsurancePolicy policy = insertPolicyIn('POL-MONEDA-001', 'UDI');
		InboundInsurancePayment__c inbound = createNormalizedInbound(
			'EXT-PC-MON-1',
			'POL-MONEDA-001',
			null,
			null
		);
		inbound.sourceCurrency__c = 'USD';
		update inbound;

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(new Set<Id>{ inbound.Id })
		);
		Test.stopTest();

		inbound = [
			SELECT
				candidatePolicy__c,
				inboundStatus__c,
				manualReviewRequired__c,
				manualReviewReason__c
			FROM InboundInsurancePayment__c
			WHERE Id = :inbound.Id
		];
		Assert.areEqual(policy.Id, inbound.candidatePolicy__c);
		Assert.areEqual('Revision Manual', inbound.inboundStatus__c);
		Assert.isTrue(inbound.manualReviewRequired__c);
		Assert.isTrue(
			inbound.manualReviewReason__c.startsWith('Moneda distinta'),
			inbound.manualReviewReason__c
		);
		Assert.isTrue(
			inbound.manualReviewReason__c.contains('USD') &&
			inbound.manualReviewReason__c.contains('UDI')
		);
		Assert.areEqual(
			1,
			[
				SELECT COUNT()
				FROM PaymentReconciliation__c
				WHERE inboundPayment__c = :inbound.Id
			],
			'Queda su conciliación para que una persona la apruebe o la rechace.'
		);
		Assert.areEqual(
			1,
			[
				SELECT COUNT()
				FROM AppLog__c
				WHERE eventCode__c = :CobranzaLog.EVENT_PAYMENT_CURRENCY_MISMATCH
			]
		);
	}

	@IsTest
	static void equivalentOrMissingCurrencyIsNotHeld() {
		insertPolicyIn('POL-MONEDA-002', 'UDI');
		InboundInsurancePayment__c sameWritten = createNormalizedInbound(
			'EXT-PC-MON-2',
			'POL-MONEDA-002',
			null,
			null
		);
		sameWritten.sourceCurrency__c = 'MXV';
		InboundInsurancePayment__c withoutCurrency = createNormalizedInbound(
			'EXT-PC-MON-3',
			'POL-MONEDA-002',
			null,
			null
		);
		update sameWritten;

		Test.startTest();
		System.enqueueJob(
			new InboundPolicyCandidateQueueable(
				new Set<Id>{ sameWritten.Id, withoutCurrency.Id }
			)
		);
		Test.stopTest();

		for (InboundInsurancePayment__c rec : [
			SELECT manualReviewReason__c
			FROM InboundInsurancePayment__c
			WHERE Id IN :new Set<Id>{ sameWritten.Id, withoutCurrency.Id }
		]) {
			Assert.isTrue(
				rec.manualReviewReason__c == null ||
				!rec.manualReviewReason__c.startsWith('Moneda distinta'),
				'MXV es UDI, y un pago sin moneda se toma en la de la póliza.'
			);
		}
		Assert.areEqual(
			0,
			[
				SELECT COUNT()
				FROM AppLog__c
				WHERE eventCode__c = :CobranzaLog.EVENT_PAYMENT_CURRENCY_MISMATCH
			]
		);
	}

	private static InsurancePolicy insertPolicyIn(
		String policyNumber,
		String currencyCode
	) {
		InsurancePolicy policy = new InsurancePolicy(
			Moneda__c = currencyCode,
			Name = policyNumber,
			PolicyName = 'Moneda',
			NameInsuredId = CollectionsTestDataFactory.getDefaultInsuredAccountId(),
			Status = 'Vigente',
			PremiumAmount = 1000,
			PremiumFrequency = 'Mensual',
			PaymentDueDate = Date.today()
		);
		insert policy;
		return policy;
	}

	private static InboundInsurancePayment__c createNormalizedInbound(
		String externalId,
		String policyNumber,
		String installmentNumber,
		Date dueDate
	) {
		InboundInsurancePayment__c rec = new InboundInsurancePayment__c(
			externalPaymentId__c = externalId,
			inboundStatus__c = 'Normalizado',
			sourceAmount__c = 500,
			sourcePaymentDate__c = Date.today(),
			sourcePolicyNumber__c = policyNumber,
			sourceSystem__c = 'MuleSoft',
			receivedAt__c = System.now(),
			parsedAt__c = System.now(),
			sourceInstallmentNumber__c = installmentNumber,
			sourceDueDate__c = dueDate
		);
		insert rec;
		return rec;
	}
}
