/**
 *   @name: LongTermPolicyInstallmentBatch
 *   @version: 1.0
 *   @creation date: 26/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Proceso diario que prepara las cuotas del año de poliza que empieza en las
 *                 polizas de largo plazo (LongTermPolicyInstallmentService). Se programa una sola
 *                 vez con scheduleDaily(); cada ejecucion vuelve a comprobar que cuotas faltan,
 *                 asi que correrlo dos veces el mismo dia no cambia nada.
 */
public with sharing class LongTermPolicyInstallmentBatch implements Database.Batchable<SObject>, Schedulable {
	public static final String JOB_NAME = 'Cuotas anuales de polizas de largo plazo';
	// Todos los dias a las 02:00, despues del vencimiento de polizas (01:00) y de cuotas (01:30).
	public static final String DAILY_CRON = '0 0 2 * * ?';
	// Una poliza mensual son 12 cuotas: 50 polizas son 600, tres tandas del trigger de cuotas.
	public static final Integer BATCH_SIZE = 50;
	private static final String POLICY_STATUS_ACTIVE = 'Vigente';

	// Dia de referencia; vacio = hoy en Mexico. Permite probar un aniversario sin esperarlo.
	private final Date referenceDate;

	public LongTermPolicyInstallmentBatch() {
		this(null);
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Proceso con un dia de referencia distinto de hoy.
	 * @param referenceDate: Dia que se toma como hoy; vacio = hoy en Mexico.
	 */
	public LongTermPolicyInstallmentBatch(Date referenceDate) {
		this.referenceDate = referenceDate;
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Programa el proceso diario.
	 * @return Id del trabajo programado.
	 */
	public static Id scheduleDaily() {
		return scheduleAs(JOB_NAME);
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Programa el proceso con un nombre concreto. En una organizacion no puede
	 *               haber dos trabajos con el mismo nombre, asi que una prueba usa el suyo.
	 * @param jobName: Nombre del trabajo programado.
	 * @return Id del trabajo programado.
	 */
	@TestVisible
	private static Id scheduleAs(String jobName) {
		return System.schedule(
			jobName,
			DAILY_CRON,
			new LongTermPolicyInstallmentBatch()
		);
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Lanza el proceso por lotes desde la programacion.
	 * @param context: Contexto de la programacion.
	 * @return
	 */
	public void execute(SchedulableContext context) {
		Database.executeBatch(new LongTermPolicyInstallmentBatch(), BATCH_SIZE);
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Busca las polizas de largo plazo vigentes que todavia tienen años de pago.
	 * @param context: Contexto del proceso.
	 * @return Localizador de las polizas candidatas.
	 */
	public Database.QueryLocator start(Database.BatchableContext context) {
		Date today = referenceDay();
		return Database.getQueryLocator(
			[
				SELECT Id
				FROM InsurancePolicy
				WHERE
					Status = :POLICY_STATUS_ACTIVE
					AND premiumPaymentEndDate__c > :today
			]
		);
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Prepara las cuotas que falten en las polizas del lote.
	 * @param context: Contexto del proceso.
	 * @param scope: Polizas del lote.
	 * @return
	 */
	public void execute(
		Database.BatchableContext context,
		List<InsurancePolicy> scope
	) {
		AppLogger.setJobContext(context.getJobId());
		LongTermPolicyInstallmentService.prepareUpcomingYears(
			new Map<Id, InsurancePolicy>(scope).keySet(),
			referenceDay()
		);
		AppLogger.flush();
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Sin tareas al terminar: cada fallo ya quedo registrado en su lote.
	 * @param context: Contexto del proceso.
	 * @return
	 */
	public void finish(Database.BatchableContext context) {
		return;
	}

	private Date referenceDay() {
		return referenceDate != null
			? referenceDate
			: PolicyStatusService.todayInMexico();
	}
}
