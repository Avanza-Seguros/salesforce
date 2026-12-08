/**
 *   @name: BanxicoExchangeRateServiceLatestTest
 *   @version: 2.0
 *   @creation date: 30/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Valida la carga diaria de tipos de cambio: trae desde el día siguiente al último
 *                 cargado (sin huecos) hasta lo ya publicado por adelantado, no duplica, salta los días sin
 *                 dato, registra el fallo de una serie sin perder la otra, avisa de un hueco de más de
 *                 un año y pone al día el tipo de hoy.
 */
@IsTest
private class BanxicoExchangeRateServiceLatestTest {
	private static final Date TODAY = Date.newInstance(2026, 1, 2);

	@IsTest
	static void anEmptyHistoryLoadsFromTodayWithWhatIsPublishedAhead() {
		Test.setMock(HttpCalloutMock.class, new BanxicoHttpMock());

		Test.startTest();
		BanxicoExchangeRateService.refresh(TODAY);
		Test.stopTest();

		Assert.areEqual(2, count('USD'));
		Assert.areEqual(2, count('UDI'));
		Assert.isTrue(
			requested('SF60653', '/2026-01-02/2026-03-03'),
			'Sin histórico, trae desde hoy y lo ya publicado por adelantado: ' +
			BanxicoHttpMock.endpoints
		);
		Assert.isTrue(
			requested('SP68257', '/2026-01-02/2026-03-03'),
			'Igual la UDI: ' + BanxicoHttpMock.endpoints
		);
	}

	@IsTest
	static void aMissedDayIsFilledFromTheLastDayLoaded() {
		insert new Exchange_Rate_History__c(
			CurrencyType__c = 'USD',
			RateDate__c = Date.newInstance(2025, 12, 26),
			RateValue__c = 17.0,
			UniqueKey__c = 'USD_2025-12-26'
		);
		Test.setMock(HttpCalloutMock.class, new BanxicoHttpMock());

		Test.startTest();
		BanxicoExchangeRateService.refresh(TODAY);
		Test.stopTest();

		Assert.isTrue(
			requested('SF60653', '/2025-12-27/2026-03-03'),
			'Trae desde el día siguiente al último cargado: ' +
			BanxicoHttpMock.endpoints
		);
	}

	@IsTest
	static void runningTwiceDoesNotDuplicate() {
		Test.setMock(HttpCalloutMock.class, new BanxicoHttpMock());
		BanxicoExchangeRateService.refresh(TODAY);

		Test.startTest();
		BanxicoExchangeRateService.refresh(TODAY);
		Test.stopTest();

		Assert.areEqual(2, count('USD'));
		Assert.areEqual(2, count('UDI'));
	}

	@IsTest
	static void aDayWithoutValueIsSkipped() {
		Test.setMock(HttpCalloutMock.class, new BanxicoHttpMock());
		BanxicoHttpMock.withMissingDay = true;

		Test.startTest();
		BanxicoExchangeRateService.refresh(TODAY);
		Test.stopTest();

		Assert.areEqual(
			0,
			[
				SELECT COUNT()
				FROM Exchange_Rate_History__c
				WHERE RateDate__c = :Date.newInstance(2026, 1, 3)
			],
			'«N/E» no es un valor'
		);
		Assert.areEqual(2, count('USD'));
	}

	@IsTest
	static void aFailingSeriesIsLoggedAndTheOtherIsSaved() {
		Test.setMock(HttpCalloutMock.class, new BanxicoHttpMock());
		BanxicoHttpMock.failingSeries.add('SF60653');

		Test.startTest();
		BanxicoExchangeRateService.refresh(TODAY);
		Test.stopTest();

		Assert.areEqual(0, count('USD'));
		Assert.areEqual(2, count('UDI'));
		AppLog__c log = [
			SELECT domain__c, message__c
			FROM AppLog__c
			WHERE eventCode__c = :BanxicoExchangeRateService.EVENT_FETCH_FAILED
		];
		Assert.areEqual('Integraciones', log.domain__c);
		Assert.isTrue(log.message__c.contains('SF60653'));
	}

	@IsTest
	static void aGapLongerThanAYearIsWarnedAndOnlyTheLastYearIsLoaded() {
		insert new Exchange_Rate_History__c(
			CurrencyType__c = 'USD',
			RateDate__c = Date.newInstance(2024, 1, 2),
			RateValue__c = 17.0,
			UniqueKey__c = 'USD_2024-01-02'
		);
		Test.setMock(HttpCalloutMock.class, new BanxicoHttpMock());

		Test.startTest();
		BanxicoExchangeRateService.refresh(TODAY);
		Test.stopTest();

		Assert.areEqual(
			1,
			[
				SELECT COUNT()
				FROM AppLog__c
				WHERE eventCode__c = :BanxicoExchangeRateService.EVENT_GAP_TOO_LONG
			]
		);
		Date since = TODAY.addDays(-BanxicoExchangeRateService.MAX_DAILY_GAP_DAYS);
		String sinceIso = Datetime.newInstance(since, Time.newInstance(12, 0, 0, 0))
			.format('yyyy-MM-dd');
		Assert.isTrue(
			requested('SF60653', '/' + sinceIso + '/2026-03-03'),
			'' + BanxicoHttpMock.endpoints
		);
	}

	@IsTest
	static void todaysRateIsUpdatedAfterTheLoad() {
		Test.setMock(HttpCalloutMock.class, new BanxicoHttpMock());

		Test.startTest();
		BanxicoExchangeRateService.refresh(TODAY);
		Test.stopTest();

		ExchangeRateToday__c vigente = ExchangeRateToday__c.getOrgDefaults();
		Assert.areEqual(17.20, vigente.USD__c);
		Assert.areEqual(8.95, vigente.UDI__c);
		Assert.areEqual(TODAY, vigente.USDDate__c);
	}

	private static Integer count(String currencyCode) {
		return [
			SELECT COUNT()
			FROM Exchange_Rate_History__c
			WHERE CurrencyType__c = :currencyCode
		];
	}

	private static Boolean requested(String series, String range) {
		for (String endpoint : BanxicoHttpMock.endpoints) {
			if (endpoint.contains(series) && endpoint.endsWith(range)) {
				return true;
			}
		}
		return false;
	}
}
