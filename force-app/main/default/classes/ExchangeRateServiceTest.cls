/**
 *   @name: ExchangeRateServiceTest
 *   @version: 1.0
 *   @creation date: 30/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida que el tipo de una fecha es el último publicado ese día o antes (un fin de
 *                 semana toma el del viernes), que el peso vale 1, que sin valor reciente no hay tipo,
 *                 que varias fechas se resuelven juntas, y que el tipo de hoy se guarda en la
 *                 configuración conservando el anterior si una moneda no tiene dato.
 */
@IsTest
private class ExchangeRateServiceTest {
	// Viernes 6 y lunes 9 de noviembre de 2026; el sábado 7 y el domingo 8 no hay dato del dólar.
	private static final Date FRIDAY = Date.newInstance(2026, 11, 6);
	private static final Date SATURDAY = Date.newInstance(2026, 11, 7);
	private static final Date MONDAY = Date.newInstance(2026, 11, 9);

	@TestSetup
	static void setupData() {
		insert new List<Exchange_Rate_History__c>{
			rate('USD', FRIDAY, 17.50),
			rate('USD', MONDAY, 17.80),
			rate('UDI', FRIDAY, 8.40),
			rate('UDI', SATURDAY, 8.41),
			rate('UDI', MONDAY, 8.43)
		};
	}

	@IsTest
	static void aWeekendTakesTheRateOfTheLastBusinessDay() {
		ExchangeRateService.Rate saturday = ExchangeRateService.rateOn(
			'USD',
			SATURDAY
		);

		Assert.areEqual(17.50, saturday.value);
		Assert.areEqual(
			FRIDAY,
			saturday.rateDate,
			'Dice de qué día es el valor que usó'
		);
	}

	@IsTest
	static void theExactDayWinsWhenItIsPublished() {
		Assert.areEqual(8.41, ExchangeRateService.rateOn('UDI', SATURDAY).value);
		Assert.areEqual(17.80, ExchangeRateService.rateOn('USD', MONDAY).value);
	}

	@IsTest
	static void pesosAreWorthOne() {
		ExchangeRateService.Rate pesos = ExchangeRateService.rateOn(
			'MXN',
			SATURDAY
		);

		Assert.areEqual(1, pesos.value);
		Assert.areEqual(SATURDAY, pesos.rateDate);
	}

	@IsTest
	static void withoutARecentValueThereIsNoRate() {
		Assert.isNull(
			ExchangeRateService.rateOn('USD', FRIDAY.addDays(-1)),
			'Antes del histórico no hay tipo'
		);
		Assert.isNull(
			ExchangeRateService.rateOn(
				'USD',
				MONDAY.addDays(ExchangeRateService.LOOKBACK_DAYS + 1)
			),
			'Un valor de hace más de un mes no es el tipo de ese día'
		);
		Assert.isNull(
			ExchangeRateService.rateOn('EUR', MONDAY),
			'Moneda sin histórico'
		);
	}

	@IsTest
	static void manyDaysAreResolvedWithOneQuery() {
		Set<Date> days = new Set<Date>{
			FRIDAY,
			SATURDAY,
			MONDAY,
			FRIDAY.addDays(-1)
		};

		Test.startTest();
		Map<Date, ExchangeRateService.Rate> rates = ExchangeRateService.ratesOn(
			'USD',
			days
		);
		Integer queries = Limits.getQueries();
		Test.stopTest();

		Assert.areEqual(1, queries);
		Assert.areEqual(
			3,
			rates.size(),
			'El día anterior al histórico no tiene tipo'
		);
		Assert.areEqual(17.50, rates.get(SATURDAY).value);
		Assert.areEqual(17.80, rates.get(MONDAY).value);
	}

	@IsTest
	static void todaysRateIsSavedForEveryone() {
		ExchangeRateService.refreshToday(SATURDAY);

		ExchangeRateToday__c vigente = ExchangeRateToday__c.getOrgDefaults();
		Assert.areEqual(8.41, vigente.UDI__c);
		Assert.areEqual(SATURDAY, vigente.UDIDate__c);
		Assert.areEqual(17.50, vigente.USD__c);
		Assert.areEqual(FRIDAY, vigente.USDDate__c);
	}

	@IsTest
	static void aCurrencyWithoutValueKeepsThePreviousOne() {
		ExchangeRateService.refreshToday(MONDAY);
		delete [
			SELECT Id
			FROM Exchange_Rate_History__c
			WHERE CurrencyType__c = 'USD'
		];

		ExchangeRateService.refreshToday(MONDAY.addDays(1));

		ExchangeRateToday__c vigente = ExchangeRateToday__c.getOrgDefaults();
		Assert.areEqual(
			17.80,
			vigente.USD__c,
			'Sin dato nuevo, sigue el último conocido'
		);
		Assert.areEqual(MONDAY, vigente.USDDate__c);
		Assert.areEqual(8.43, vigente.UDI__c);
	}

	private static Exchange_Rate_History__c rate(
		String currencyCode,
		Date day,
		Decimal value
	) {
		return new Exchange_Rate_History__c(
			CurrencyType__c = currencyCode,
			RateDate__c = day,
			RateValue__c = value,
			Source__c = 'BANXICO',
			UniqueKey__c = currencyCode + '_' + String.valueOf(day)
		);
	}
}
