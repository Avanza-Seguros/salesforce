/**
 *   @name: BanxicoExchangeRateService
 *   @version: 2.0
 *   @creation date: 30/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Trae de Banxico los tipos de cambio de las series activas (ExchangeRateSeries__mdt) y
 *                 los guarda en el histórico (Exchange_Rate_History__c), sin duplicar: la llave es
 *                 moneda + fecha. La carga diaria trae todo lo que falta desde el último día cargado de
 *                 cada moneda, así un día sin carga no deja hueco; trae también lo que Banxico ya
 *                 publicó por adelantado (la UDI, hasta el día 10 del mes siguiente; el dólar para
 *                 solventar obligaciones, los días de liquidación ya determinados). Al terminar pone al día el tipo de hoy. Los fallos de Banxico quedan en
 *                 el historial de la aplicación y no detienen a las demás series.
 */
public with sharing class BanxicoExchangeRateService {
	private static final String CONFIG_NAME = 'Banxico_API';
	private static final String SOURCE = 'BANXICO';
	private static final String STAGE = 'Tipos de cambio';
	public static final String EVENT_FETCH_FAILED = 'EXCHANGE_RATE_FETCH_FAILED';
	public static final String EVENT_GAP_TOO_LONG = 'EXCHANGE_RATE_GAP_TOO_LONG';

	// Banxico publica valores por adelantado: se piden hasta 60 días y devuelve lo que ya tiene.
	public static final Integer DAYS_AHEAD = 60;
	// Más de esto en una corrida diaria es un hueco grande: se carga con BanxicoQueueable por tramos.
	public static final Integer MAX_DAILY_GAP_DAYS = 366;

	/** Carga diaria con la fecha de hoy. */
	public static void fetchLatestRates() {
		refresh(Date.today());
	}

	/**
	 * @description: Trae, por cada serie activa, desde el día siguiente al último cargado hasta lo
	 *               ya publicado (se pide hasta hoy + 60) y pone al día el tipo de hoy. Si una moneda no tiene
	 *               nada cargado, trae solo hoy: el histórico se carga aparte.
	 * @param today: Día de referencia.
	 * @return
	 */
	public static void refresh(Date today) {
		Map<String, Date> lastLoaded = lastLoadedByCurrency();
		List<Exchange_Rate_History__c> records = new List<Exchange_Rate_History__c>();
		for (ExchangeRateSeries__mdt series : activeSeries()) {
			Date untilDay = today.addDays(DAYS_AHEAD);
			Date lastDay = lastLoaded.get(series.CurrencyType__c);
			Date sinceDay = lastDay == null ? today : lastDay.addDays(1);
			if (sinceDay < today.addDays(-MAX_DAILY_GAP_DAYS)) {
				AppLogger.warn(
					AppLogger.DOMAIN_INTEGRACIONES,
					STAGE,
					EVENT_GAP_TOO_LONG,
					'El histórico de ' +
						series.CurrencyType__c +
						' termina el ' +
						lastDay.format() +
						': la carga diaria solo trae el último año. El resto se carga con la carga histórica.'
				);
				sinceDay = today.addDays(-MAX_DAILY_GAP_DAYS);
			}
			if (sinceDay > untilDay) {
				continue;
			}
			records.addAll(fetchRange(series, sinceDay, untilDay));
		}
		save(records);
		ExchangeRateService.refreshToday(today);
		AppLogger.flush();
	}

	/**
	 * @description: Trae un rango de fechas de todas las series activas. Lo usa la carga histórica.
	 * @param startDate: Primer día.
	 * @param endDate: Último día.
	 * @return
	 */
	public static void fetchHistoricalRates(Date startDate, Date endDate) {
		List<Exchange_Rate_History__c> records = new List<Exchange_Rate_History__c>();
		for (ExchangeRateSeries__mdt series : activeSeries()) {
			records.addAll(fetchRange(series, startDate, endDate));
		}
		save(records);
		AppLogger.flush();
	}

	private static List<ExchangeRateSeries__mdt> activeSeries() {
		return [
			SELECT SeriesCode__c, CurrencyType__c
			FROM ExchangeRateSeries__mdt
			WHERE Active__c = TRUE
		];
	}

	private static Map<String, Date> lastLoadedByCurrency() {
		Map<String, Date> result = new Map<String, Date>();
		for (AggregateResult row : [
			SELECT CurrencyType__c currencyCode, MAX(RateDate__c) lastDay
			FROM Exchange_Rate_History__c
			GROUP BY CurrencyType__c
		]) {
			result.put((String) row.get('currencyCode'), (Date) row.get('lastDay'));
		}
		return result;
	}

	/** Valores de una serie entre dos fechas; ante cualquier fallo, lo registra y devuelve vacío. */
	private static List<Exchange_Rate_History__c> fetchRange(
		ExchangeRateSeries__mdt series,
		Date sinceDay,
		Date untilDay
	) {
		List<Exchange_Rate_History__c> records = new List<Exchange_Rate_History__c>();
		String path =
			'/' +
			series.SeriesCode__c +
			'/datos/' +
			isoDay(sinceDay) +
			'/' +
			isoDay(untilDay);
		try {
			HttpResponse res = IntegrationHttpClient.send(CONFIG_NAME, path, null);
			if (res.getStatusCode() != 200) {
				logFailure(
					series,
					sinceDay,
					untilDay,
					'Banxico respondió ' + res.getStatusCode() + ': ' + res.getBody()
				);
				return records;
			}
			for (Object item : datos(res.getBody())) {
				Map<String, Object> rate = (Map<String, Object>) item;
				Date rateDate = IntegrationDataUtils.parseDateDDMMYYYY(
					(String) rate.get('fecha')
				);
				Decimal value = parseValue((String) rate.get('dato'));
				// Banxico marca con «N/E» los días sin dato: no se guardan.
				if (rateDate == null || value == null) {
					continue;
				}
				records.add(
					new Exchange_Rate_History__c(
						RateDate__c = rateDate,
						RateValue__c = value,
						CurrencyType__c = series.CurrencyType__c,
						SeriesCode__c = series.SeriesCode__c,
						Source__c = SOURCE,
						UniqueKey__c = series.CurrencyType__c +
							'_' +
							String.valueOf(rateDate)
					)
				);
			}
		} catch (Exception e) {
			logFailure(series, sinceDay, untilDay, e.getMessage());
		}
		return records;
	}

	private static List<Object> datos(String body) {
		Map<String, Object> json = (Map<String, Object>) JSON.deserializeUntyped(
			body
		);
		Map<String, Object> bmx = (Map<String, Object>) json.get('bmx');
		List<Object> seriesData = (List<Object>) bmx.get('series');
		if (seriesData == null || seriesData.isEmpty()) {
			return new List<Object>();
		}
		List<Object> datos = (List<Object>) ((Map<String, Object>) seriesData[0])
			.get('datos');
		return datos == null ? new List<Object>() : datos;
	}

	private static Decimal parseValue(String raw) {
		if (String.isBlank(raw)) {
			return null;
		}
		String clean = raw.trim().replace(',', '');
		try {
			return Decimal.valueOf(clean);
		} catch (TypeException e) {
			return null;
		}
	}

	private static void save(List<Exchange_Rate_History__c> records) {
		if (!records.isEmpty()) {
			upsert records UniqueKey__c;
		}
	}

	private static void logFailure(
		ExchangeRateSeries__mdt series,
		Date sinceDay,
		Date untilDay,
		String reason
	) {
		AppLogger.error(
			AppLogger.DOMAIN_INTEGRACIONES,
			STAGE,
			EVENT_FETCH_FAILED,
			'No se pudo traer de Banxico la serie ' +
				series.SeriesCode__c +
				' (' +
				series.CurrencyType__c +
				') del ' +
				sinceDay.format() +
				' al ' +
				untilDay.format() +
				'. Se sigue usando el último tipo conocido. Motivo: ' +
				reason
		);
	}

	private static String isoDay(Date day) {
		return Datetime.newInstance(day, Time.newInstance(12, 0, 0, 0))
			.format('yyyy-MM-dd');
	}
}
