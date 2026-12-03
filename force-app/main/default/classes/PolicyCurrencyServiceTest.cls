/**
 *   @name: PolicyCurrencyServiceTest
 *   @version: 1.0
 *   @creation date: 01/12/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida que la póliza guarda su moneda como código, la toma de la oportunidad si no trae una
 *                 reconocible al darse de alta, y no se guarda sin moneda en Inicial o Vigente.
 */
@IsTest
private class PolicyCurrencyServiceTest {
	@TestSetup
	static void setupData() {
		CollectionsTestDataFactory.createInsuredAccount();
	}

	@IsTest
	static void savesTheCodeOfWhatComes() {
		InsurancePolicy pesos = policy('POL-MON-1', 'Pesos mexicanos', 'Inicial');
		InsurancePolicy mxv = policy('POL-MON-2', 'MXV', 'Vigente');
		InsurancePolicy dollars = policy(
			'POL-MON-3',
			'DOLARES AMERICANOS',
			'Vencido'
		);
		insert new List<InsurancePolicy>{ pesos, mxv, dollars };

		Assert.areEqual('MXN', currencyOf(pesos.Id));
		Assert.areEqual('UDI', currencyOf(mxv.Id));
		Assert.areEqual('USD', currencyOf(dollars.Id));
	}

	@IsTest
	static void takesTheOpportunityCurrencyWhenThePdfHasNone() {
		Opportunity opp = opportunityIn('Udis');
		InsurancePolicy unread = policy(
			'POL-MON-4',
			'PESOS MINI, COOPER S',
			'Inicial'
		);
		unread.SourceOpportunityId = opp.Id;
		InsurancePolicy empty = policy('POL-MON-5', null, 'Inicial');
		empty.SourceOpportunityId = opp.Id;
		insert new List<InsurancePolicy>{ unread, empty };

		Assert.areEqual('UDI', currencyOf(unread.Id));
		Assert.areEqual('UDI', currencyOf(empty.Id));
	}

	@IsTest
	static void anOperationalPolicyNeedsItsCurrency() {
		Database.SaveResult result = Database.insert(
			policy('POL-MON-6', null, 'Inicial'),
			false
		);

		Assert.isFalse(result.isSuccess());
		Assert.areEqual(
			PolicyCurrencyService.ERROR_REQUIRED,
			result.getErrors()[0].getMessage()
		);
	}

	@IsTest
	static void textThatIsNotACurrencyIsRejected() {
		Database.SaveResult result = Database.insert(
			policy('POL-MON-7', 'EUR', 'Vencido'),
			false
		);

		Assert.isFalse(result.isSuccess());
		Assert.isTrue(
			result.getErrors()[0].getMessage().contains('«EUR» no se reconoce')
		);
	}

	@IsTest
	static void aClosedPolicyMayHaveNoCurrency() {
		InsurancePolicy expired = policy('POL-MON-8', null, 'Vencido');
		insert expired;

		Assert.isNull(currencyOf(expired.Id));
	}

	@IsTest
	static void changingTheCurrencyNormalizesIt() {
		InsurancePolicy pol = policy('POL-MON-9', 'MXN', 'Vigente');
		insert pol;

		update new InsurancePolicy(Id = pol.Id, Moneda__c = 'udis');

		Assert.areEqual('UDI', currencyOf(pol.Id));
	}

	@IsTest
	static void anUpdateThatDoesNotTouchCurrencyOrStatusIsLeftAlone() {
		InsurancePolicy pol = policy('POL-MON-10', null, 'Vencido');
		insert pol;

		Database.SaveResult result = Database.update(
			new InsurancePolicy(Id = pol.Id, PolicyName = 'Otro nombre'),
			false
		);

		Assert.isTrue(result.isSuccess());
	}

	@IsTest
	static void reopeningAPolicyWithoutCurrencyIsNotAllowed() {
		InsurancePolicy pol = policy('POL-MON-11', null, 'Vencido');
		insert pol;

		Database.SaveResult result = Database.update(
			new InsurancePolicy(Id = pol.Id, Status = 'Vigente'),
			false
		);

		Assert.isFalse(result.isSuccess());
		Assert.areEqual(
			PolicyCurrencyService.ERROR_REQUIRED,
			result.getErrors()[0].getMessage()
		);
	}

	private static InsurancePolicy policy(
		String policyNumber,
		String currencyText,
		String status
	) {
		return new InsurancePolicy(
			Name = policyNumber,
			PolicyName = 'Moneda',
			NameInsuredId = CollectionsTestDataFactory.getDefaultInsuredAccountId(),
			Status = status,
			Moneda__c = currencyText,
			// Una póliza operativa necesita prima, frecuencia y fecha de pago para guardarse.
			PremiumAmount = 1000,
			PremiumFrequency = 'Mensual',
			PaymentDueDate = Date.today()
		);
	}

	// Con los campos que la org exige a una oportunidad: etapa abierta, ramo y agente relacionado.
	private static Opportunity opportunityIn(String currencyValue) {
		String stage = 'Prospecting';
		for (OpportunityStage s : [
			SELECT MasterLabel
			FROM OpportunityStage
			WHERE IsActive = TRUE AND IsClosed = FALSE
			ORDER BY SortOrder
			LIMIT 1
		]) {
			stage = s.MasterLabel;
		}
		Agente__c agent = new Agente__c(
			Name = 'Agente Moneda',
			Status__c = 'Nuevo',
			Estado_Civil__c = 'Casado'
		);
		insert agent;
		Opportunity opp = new Opportunity(
			Name = 'Oportunidad en ' + currencyValue,
			AccountId = CollectionsTestDataFactory.getDefaultInsuredAccountId(),
			StageName = stage,
			CloseDate = Date.today().addDays(30),
			Agente_Relacionado__c = agent.Id,
			Moneda__c = currencyValue
		);
		opp.put('Ramo__c', 'Vida');
		insert opp;
		return opp;
	}

	private static String currencyOf(Id policyId) {
		return [SELECT Moneda__c FROM InsurancePolicy WHERE Id = :policyId]
		.Moneda__c;
	}
}
