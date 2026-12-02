/**
 *   @name: ExchangeRateService
 *   @version: 1.0
 *   @creation date: 30/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Tipo de cambio a pesos de una moneda en una fecha, leído del histórico de Banxico
 *                 (Exchange_Rate_History__c). El tipo de una fecha es el último publicado ese día o
 *                 antes, así un fin de semana o un festivo toman el del último día hábil; el peso vale
 *                 1. Si en el mes anterior a la fecha no hay ningún valor publicado, no hay tipo: nunca
 *                 se inventa ni se pone 0. También guarda el tipo de hoy en la configuración «Tipo de
 *                 cambio vigente», que leen los importes en pesos.
 */
public with sharing class ExchangeRateService {
	public static final String MXN = 'MXN';
	public static final String UDI = 'UDI';
	public static final String USD = 'USD';

	// Un valor más antiguo que esto no sirve para una fecha: significa que el histórico tiene un
	// hueco, y el tipo que daría no sería el de ese día.
	@TestVisible
	private static final Integer LOOKBACK_DAYS = 31;

	/** Tipo de cambio de una moneda en una fecha y la fecha del valor de Banxico que se usó. */
	public class Rate {
		public Decimal value;
		public Date rateDate;

		public Rate(Decimal value, Date rateDate) {
			this.value = value;
			this.rateDate = rateDate;
		}
	}

	/**
	 * @description: Tipo de cambio de una moneda en una fecha.
	 * @param currencyCode: MXN, UDI o USD.
	 * @param day: Fecha del importe que se quiere convertir.
	 * @return Rate El tipo y la fecha del valor usado, o null si no hay tipo para esa fecha.
	 */
	public static Rate rateOn(String currencyCode, Date day) {
		return ratesOn(currencyCode, new Set<Date>{ day }).get(day);
	}

	/**
	 * @description: Tipos de cambio de una moneda en varias fechas, con una sola consulta.
	 * @param currencyCode: MXN, UDI o USD.
	 * @param days: Fechas de los importes.
	 * @return Map<Date, Rate> Tipo por fecha; las fechas sin tipo no están en el mapa.
	 */
	public static Map<Date, Rate> ratesOn(String currencyCode, Set<Date> days) {
		Map<Date, Rate> result = new Map<Date, Rate>();
		Set<Date> wanted = new Set<Date>(days);
		wanted.remove(null);
		if (wanted.isEmpty() || String.isBlank(currencyCode)) {
			return result;
		}
		if (MXN.equals(currencyCode)) {
			for (Date day : wanted) {
				result.put(day, new Rate(1, day));
			}
			return result;
		}

		List<Date> ordered = new List<Date>(wanted);
		ordered.sort();
		Date earliest = ordered[0].addDays(-LOOKBACK_DAYS);
		Date latest = ordered[ordered.size() - 1];
		List<Exchange_Rate_History__c> history = [
			SELECT RateDate__c, RateValue__c
			FROM Exchange_Rate_History__c
			WHERE
				CurrencyType__c = :currencyCode
				AND RateDate__c >= :earliest
				AND RateDate__c <= :latest
				AND RateValue__c != NULL
			ORDER BY RateDate__c ASC
		];

		// Las fechas y el histórico van en orden: cada fecha toma el último valor que no la pasa.
		Integer position = 0;
		Exchange_Rate_History__c lastSeen = null;
		for (Date day : ordered) {
			while (
				position < history.size() &&
				history[position].RateDate__c <= day
			) {
				lastSeen = history[position];
				position++;
			}
			if (
				lastSeen != null &&
				lastSeen.RateDate__c >= day.addDays(-LOOKBACK_DAYS)
			) {
				result.put(day, new Rate(lastSeen.RateValue__c, lastSeen.RateDate__c));
			}
		}
		return result;
	}

	/**
	 * @description: Guarda en «Tipo de cambio vigente» el tipo de la UDI y del dólar del día dado.
	 *               Si una moneda no tiene tipo ese día, conserva el que había.
	 * @param today: Día de hoy.
	 * @return
	 */
	public static void refreshToday(Date today) {
		ExchangeRateToday__c current = ExchangeRateToday__c.getOrgDefaults();
		if (current == null) {
			current = new ExchangeRateToday__c();
		}
		Rate udiToday = rateOn(UDI, today);
		Rate usdToday = rateOn(USD, today);
		if (udiToday != null) {
			current.UDI__c = udiToday.value;
			current.UDIDate__c = udiToday.rateDate;
		}
		if (usdToday != null) {
			current.USD__c = usdToday.value;
			current.USDDate__c = usdToday.rateDate;
		}
		if (current.SetupOwnerId == null) {
			current.SetupOwnerId = UserInfo.getOrganizationId();
		}
		upsert current;
	}
}
