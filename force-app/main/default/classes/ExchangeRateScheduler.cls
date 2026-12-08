/**
 *   @name: ExchangeRateScheduler
 *   @version: 2.0
 *   @creation date: 30/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Carga diaria de tipos de cambio de Banxico. Corre dos veces al día: a primera hora
 *                 (ya está publicado el tipo del Diario Oficial y la UDI) y a las 13:00 (ya está el FIX
 *                 del día). Cada corrida trae todo lo que falta desde el último día cargado, así que
 *                 repetirla no duplica nada.
 */
global with sharing class ExchangeRateScheduler implements Schedulable {
	public static final String JOB_NAME_MORNING = 'Tipos de cambio Banxico (mañana)';
	public static final String JOB_NAME_AFTERNOON = 'Tipos de cambio Banxico (tarde)';
	public static final String CRON_MORNING = '0 0 7 * * ?';
	public static final String CRON_AFTERNOON = '0 0 13 * * ?';

	global void execute(SchedulableContext sc) {
		System.enqueueJob(new BanxicoQueueable());
	}

	/**
	 * @description: Programa las dos corridas diarias. Se llama una vez por org.
	 * @return List<Id> Los trabajos programados.
	 */
	public static List<Id> scheduleDaily() {
		return scheduleAs(JOB_NAME_MORNING, JOB_NAME_AFTERNOON);
	}

	// Las pruebas programan con otros nombres: los trabajos de la org son visibles en las pruebas y
	// el nombre de un trabajo programado no se puede repetir.
	@TestVisible
	private static List<Id> scheduleAs(String morningName, String afternoonName) {
		return new List<Id>{
			System.schedule(morningName, CRON_MORNING, new ExchangeRateScheduler()),
			System.schedule(
				afternoonName,
				CRON_AFTERNOON,
				new ExchangeRateScheduler()
			)
		};
	}
}
