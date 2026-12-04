/**
 *   @name: LongTermPolicyInstallmentService
 *   @version: 1.0
 *   @creation date: 26/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Prepara las cuotas de cada año de una poliza de largo plazo: una poliza de vida
 *                 que dura decadas, es un solo registro de la emision al fin del seguro y solo se
 *                 paga durante sus años de pago (premiumPaymentEndDate__c). El plan inicial trae
 *                 el primer año; aqui se añaden al mismo plan las cuotas de cada año de poliza
 *                 (de aniversario a aniversario del inicio) antes de que empiece, mientras ese
 *                 aniversario sea anterior al fin del pago de primas.
 *                 Las cuotas salen de la prima anual y la forma de pago vigentes de la poliza y se
 *                 marcan como estimadas: el recibo que emita la aseguradora es el dato real. Cada
 *                 una lleva su numero dentro del año, que es como numera la aseguradora sus
 *                 recibos (el 7/12 de un pago mensual), para que el pago de ese recibo encuentre su
 *                 cuota por numero y fecha. Nunca cambia datos de la poliza ni toca cuotas que ya
 *                 existen: si el año ya tiene alguna cuota viva (de la carga, de un recibo o de una
 *                 ejecucion anterior), ese año no se toca.
 */
public with sharing class LongTermPolicyInstallmentService {
	// Dias de antelacion: el pago anticipado y el recibo que la aseguradora emite en el aniversario
	// tienen que encontrar ya su cuota.
	public static final Integer LEAD_DAYS = 30;

	private static final String POLICY_STATUS_ACTIVE = 'Vigente';
	// Con el cobro detenido por la aseguradora no se generan cuotas nuevas.
	private static final String CARRIER_STATUS_EXTENDED = 'VIGOR PRORROGADO';
	private static final String PLAN_STATUS_ACTIVE = 'Activo';
	private static final String PLAN_STATUS_COMPLETED = 'Completado';
	private static final String INSTALLMENT_STATUS_CANCELLED = 'Cancelado';
	private static final String PLAN_STATUS_REPLACED = 'Reemplazado';
	private static final Map<String, Integer> PAYMENTS_PER_YEAR = new Map<String, Integer>{
		'Mensual' => 12,
		'Trimestral' => 4,
		'Semestral' => 2,
		'Anual' => 1
	};

	// Fuerza el fallo del guardado de las cuotas de estas polizas para probar que no queda ningun
	// año a medias y que las demas polizas del lote siguen.
	@TestVisible
	private static Set<Id> failForTest = new Set<Id>();

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Añade a cada poliza de largo plazo las cuotas del año de poliza que le toca:
	 *               el que empieza dentro de los proximos LEAD_DAYS dias y, si al que empezo hace
	 *               LEAD_DAYS dias o menos le faltan todas sus cuotas (por ejemplo, porque el proceso
	 *               no corrio ese dia), tambien ese. Nunca el primer año, que es del plan inicial,
	 *               ni años que empezaron antes.
	 * @param policyIds: Polizas a revisar.
	 * @param today: Dia de referencia.
	 * @return Integer Numero de polizas a las que se les añadio al menos un año.
	 */
	public static Integer prepareUpcomingYears(Set<Id> policyIds, Date today) {
		if (policyIds == null || policyIds.isEmpty() || today == null) {
			return 0;
		}

		Map<Id, InsurancePolicy> policiesById = new Map<Id, InsurancePolicy>();
		for (InsurancePolicy policy : [
			SELECT
				Id,
				EffectiveDate,
				ExpirationDate,
				premiumPaymentEndDate__c,
				PremiumAmount,
				PremiumFrequency,
				Status,
				carrierPolicyStatusRaw__c
			FROM InsurancePolicy
			WHERE Id IN :policyIds
		]) {
			if (isCollectable(policy)) {
				policiesById.put(policy.Id, policy);
			}
		}
		if (policiesById.isEmpty()) {
			return 0;
		}

		Map<Id, List<Date>> yearsByPolicyId = new Map<Id, List<Date>>();
		for (InsurancePolicy policy : policiesById.values()) {
			List<Date> years = candidateYearStarts(policy, today);
			if (!years.isEmpty()) {
				yearsByPolicyId.put(policy.Id, years);
			}
		}
		if (yearsByPolicyId.isEmpty()) {
			return 0;
		}

		PlanBook book = loadPlans(yearsByPolicyId.keySet());
		List<PreparedYear> prepared = new List<PreparedYear>();

		for (Id policyId : yearsByPolicyId.keySet()) {
			InsurancePolicy policy = policiesById.get(policyId);
			for (Date yearStart : yearsByPolicyId.get(policyId)) {
				if (
					book.hasLiveInstallmentIn(policyId, yearStart, yearStart.addYears(1))
				) {
					continue;
				}
				String skipReason = skipReason(policy, book, policyId);
				if (skipReason != null) {
					logSkipOnce(policyId, yearStart, today, skipReason);
					continue;
				}
				PreparedYear year = buildYear(
					policy,
					book.targetPlan(policyId),
					yearStart
				);
				if (!year.installments.isEmpty()) {
					prepared.add(year);
				}
			}
		}

		Integer policiesPrepared = save(prepared, book);
		AppLogger.flush();
		return policiesPrepared;
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Una poliza entra si es de largo plazo, esta vigente, todavia tiene años de
	 *               pago por delante y la aseguradora no tiene el cobro detenido.
	 * @param policy: Poliza.
	 * @return Boolean Si puede recibir cuotas.
	 */
	private static Boolean isCollectable(InsurancePolicy policy) {
		return policy.premiumPaymentEndDate__c != null &&
			policy.EffectiveDate != null &&
			POLICY_STATUS_ACTIVE.equals(policy.Status) &&
			!CARRIER_STATUS_EXTENDED.equals(
				policy.carrierPolicyStatusRaw__c == null
					? null
					: policy.carrierPolicyStatusRaw__c.trim().toUpperCase()
			);
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Inicios de los años de poliza que podrian necesitar cuotas: el siguiente si
	 *               empieza dentro de LEAD_DAYS dias y el que esta en curso si empezo hace LEAD_DAYS
	 *               dias o menos y no es el primero (cubre un aniversario que paso sin que el proceso
	 *               corriera). Un año que empezo hace mas no se rellena: crearia deuda que nadie pidio.
	 *               Cada aniversario se calcula desde el inicio y no desde el anterior, para que un
	 *               29 de febrero no vaya corriendo la fecha. Solo valen los que empiezan antes del
	 *               fin del pago de primas y del fin del seguro.
	 * @param policy: Poliza de largo plazo.
	 * @param today: Dia de referencia.
	 * @return List<Date> Inicios de año candidatos, en orden.
	 */
	@TestVisible
	private static List<Date> candidateYearStarts(
		InsurancePolicy policy,
		Date today
	) {
		Date start = dayOf(policy.EffectiveDate);
		Date expiration = dayOf(policy.ExpirationDate);
		List<Date> years = new List<Date>();
		if (start == null || today < start) {
			return years;
		}

		Integer elapsed = today.year() - start.year();
		if (start.addYears(elapsed) > today) {
			elapsed--;
		}
		Date current = start.addYears(elapsed);
		Date next = start.addYears(elapsed + 1);

		if (
			elapsed >= 1 &&
			current >= today.addDays(-LEAD_DAYS) &&
			startsBeforeEnd(current, policy, expiration)
		) {
			years.add(current);
		}
		if (
			next <= today.addDays(LEAD_DAYS) &&
			startsBeforeEnd(next, policy, expiration)
		) {
			years.add(next);
		}
		return years;
	}

	private static Boolean startsBeforeEnd(
		Date yearStart,
		InsurancePolicy policy,
		Date expiration
	) {
		return yearStart < policy.premiumPaymentEndDate__c &&
			(expiration == null ||
			yearStart < expiration);
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Motivo por el que no se pueden preparar las cuotas, o null si se puede.
	 * @param policy: Poliza.
	 * @param book: Planes de las polizas.
	 * @param policyId: Id de la poliza.
	 * @return String Motivo legible, o null.
	 */
	private static String skipReason(
		InsurancePolicy policy,
		PlanBook book,
		Id policyId
	) {
		if (book.hasSeveralActivePlans(policyId)) {
			return 'tiene más de un plan activo y no se puede saber a cuál añadirlas';
		}
		if (book.targetPlan(policyId) == null) {
			return 'no tiene un plan de pagos en curso (activo o completado)';
		}
		if (policy.PremiumAmount == null || policy.PremiumAmount <= 0) {
			return 'no tiene prima';
		}
		if (!PAYMENTS_PER_YEAR.containsKey(policy.PremiumFrequency)) {
			return 'su forma de pago (' +
				policy.PremiumFrequency +
				') no genera cuotas cada año';
		}
		return null;
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Las cuotas de un año de poliza: el mismo calendario que el plan inicial
	 *               (PaymentPlanTriggerHandler.buildCalendar), empezando en el aniversario, sin
	 *               las que vencerian en el fin del pago de primas o despues.
	 * @param policy: Poliza.
	 * @param plan: Plan al que se añaden.
	 * @param yearStart: Aniversario con el que empieza el año.
	 * @return PreparedYear Cuotas del año, numeradas a continuacion del plan.
	 */
	private static PreparedYear buildYear(
		InsurancePolicy policy,
		PaymentPlan__c plan,
		Date yearStart
	) {
		Integer paymentsPerYear = PAYMENTS_PER_YEAR.get(policy.PremiumFrequency);
		PaymentPlan__c calendarTemplate = new PaymentPlan__c(
			Id = plan.Id,
			planStatus__c = PLAN_STATUS_ACTIVE,
			premiumFrequency__c = policy.PremiumFrequency,
			expectedTotalAmount__c = policy.PremiumAmount,
			firstDueDate__c = yearStart,
			installmentCount__c = paymentsPerYear
		);

		PreparedYear year = new PreparedYear(policy, plan, yearStart);
		Date expiration = dayOf(policy.ExpirationDate);
		for (
			PaymentPlanInstallment__c installment : PaymentPlanTriggerHandler.buildCalendar(
				calendarTemplate
			)
		) {
			if (
				installment.dueDate__c >= policy.premiumPaymentEndDate__c ||
				(expiration != null &&
				installment.dueDate__c >= expiration)
			) {
				continue;
			}
			installment.carrierInstallmentNumber__c = installment.sequenceNumber__c;
			installment.isEstimated__c = true;
			year.installments.add(installment);
		}
		return year;
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Guarda las cuotas preparadas y pone al dia el plan. Una poliza con alguna
	 *               cuota que no se pudo guardar no se queda con el año a medias: se borran las que
	 *               si se guardaron y se registra el fallo; las demas polizas siguen.
	 * @param prepared: Años preparados.
	 * @param book: Planes de las polizas.
	 * @return Integer Polizas a las que se añadio al menos un año.
	 */
	private static Integer save(List<PreparedYear> prepared, PlanBook book) {
		if (prepared.isEmpty()) {
			return 0;
		}

		Map<Id, Decimal> nextSequenceByPlan = new Map<Id, Decimal>();
		List<PaymentPlanInstallment__c> toInsert = new List<PaymentPlanInstallment__c>();
		List<Id> policyOfRow = new List<Id>();
		for (PreparedYear year : prepared) {
			Decimal next = nextSequenceByPlan.containsKey(year.plan.Id)
				? nextSequenceByPlan.get(year.plan.Id)
				: book.maxSequence(year.plan.Id) + 1;
			for (Integer i = 0; i < year.installments.size(); i++) {
				PaymentPlanInstallment__c installment = year.installments[i];
				installment.sequenceNumber__c = next++;
				// Solo falla la ultima: asi se prueba que las que si se guardaron se deshacen.
				if (
					Test.isRunningTest() &&
					failForTest.contains(year.policy.Id) &&
					i == year.installments.size() - 1
				) {
					installment.paymentPlan__c = null;
				}
				toInsert.add(installment);
				policyOfRow.add(year.policy.Id);
			}
			nextSequenceByPlan.put(year.plan.Id, next);
		}

		Database.SaveResult[] results = Database.insert(toInsert, false);
		Map<Id, List<String>> errorsByPolicy = new Map<Id, List<String>>();
		for (Integer i = 0; i < results.size(); i++) {
			if (results[i].isSuccess()) {
				continue;
			}
			Id policyId = policyOfRow[i];
			if (!errorsByPolicy.containsKey(policyId)) {
				errorsByPolicy.put(policyId, new List<String>());
			}
			for (Database.Error error : results[i].getErrors()) {
				errorsByPolicy.get(policyId).add(error.getMessage());
			}
		}

		List<PaymentPlanInstallment__c> toUndo = new List<PaymentPlanInstallment__c>();
		for (Integer i = 0; i < results.size(); i++) {
			if (
				results[i].isSuccess() && errorsByPolicy.containsKey(policyOfRow[i])
			) {
				toUndo.add(new PaymentPlanInstallment__c(Id = results[i].getId()));
			}
		}
		if (!toUndo.isEmpty()) {
			Database.delete(toUndo, false);
		}

		Map<Id, PaymentPlan__c> plansToUpdate = new Map<Id, PaymentPlan__c>();
		Set<Id> preparedPolicies = new Set<Id>();
		for (PreparedYear year : prepared) {
			Id policyId = year.policy.Id;
			if (errorsByPolicy.containsKey(policyId)) {
				continue;
			}
			preparedPolicies.add(policyId);
			PaymentPlan__c plan = plansToUpdate.containsKey(year.plan.Id)
				? plansToUpdate.get(year.plan.Id)
				: new PaymentPlan__c(
						Id = year.plan.Id,
						installmentCount__c = book.installmentCount(year.plan.Id)
				  );
			plan.installmentCount__c += year.installments.size();
			plan.expectedTotalAmount__c = year.policy.PremiumAmount;
			plansToUpdate.put(plan.Id, plan);

			CobranzaLog.info(
					CobranzaLog.STAGE_PLAN_PAGOS,
					CobranzaLog.EVENT_LONG_TERM_YEAR_PREPARED,
					'Se añadieron ' +
						year.installments.size() +
						' cuotas estimadas del año de póliza ' +
						formatDate(year.yearStart) +
						' – ' +
						formatDate(year.yearStart.addYears(1)) +
						' (' +
						year.policy.PremiumFrequency +
						', prima anual ' +
						year.policy.PremiumAmount.setScale(2) +
						'). Su importe es el de la prima vigente: el recibo de la aseguradora es el dato real.'
				)
				.onRecord(policyId);
		}

		for (Id policyId : errorsByPolicy.keySet()) {
			CobranzaLog.error(
					CobranzaLog.STAGE_PLAN_PAGOS,
					CobranzaLog.EVENT_LONG_TERM_YEAR_FAILED,
					'No se pudieron guardar las cuotas del año de póliza; no se guardó ninguna. Motivo: ' +
					String.join(errorsByPolicy.get(policyId), '; ')
				)
				.onRecord(policyId);
		}

		updatePlans(plansToUpdate.values());
		return preparedPolicies.size();
	}

	private static void updatePlans(List<PaymentPlan__c> plans) {
		if (plans.isEmpty()) {
			return;
		}
		Database.SaveResult[] results = Database.update(plans, false);
		for (Integer i = 0; i < results.size(); i++) {
			if (results[i].isSuccess()) {
				continue;
			}
			List<String> errors = new List<String>();
			for (Database.Error error : results[i].getErrors()) {
				errors.add(error.getMessage());
			}
			CobranzaLog.error(
					CobranzaLog.STAGE_PLAN_PAGOS,
					CobranzaLog.EVENT_LONG_TERM_YEAR_FAILED,
					'Las cuotas del año se guardaron, pero no se pudo poner al día el importe y el número de cuotas del plan. Motivo: ' +
					String.join(errors, '; ')
				)
				.onRecord(plans[i].Id);
		}
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Registra por que no se prepararon las cuotas solo el dia en que el año entra
	 *               en el plazo de antelacion y el dia en que empieza: el proceso corre a diario y
	 *               repetir el mismo aviso cada dia no aporta nada.
	 * @param policyId: Poliza.
	 * @param yearStart: Inicio del año.
	 * @param today: Dia de referencia.
	 * @param reason: Motivo.
	 * @return
	 */
	private static void logSkipOnce(
		Id policyId,
		Date yearStart,
		Date today,
		String reason
	) {
		if (today != yearStart && today != yearStart.addDays(-LEAD_DAYS)) {
			return;
		}
		CobranzaLog.warn(
				CobranzaLog.STAGE_PLAN_PAGOS,
				CobranzaLog.EVENT_LONG_TERM_YEAR_SKIPPED,
				'No se prepararon las cuotas del año de póliza que empieza el ' +
					formatDate(yearStart) +
					': la póliza ' +
					reason +
					'.'
			)
			.onRecord(policyId);
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Carga los planes de las polizas y sus cuotas, sin los reemplazados: sus
	 *               cuotas se volvieron a crear en el plan que los sustituyo.
	 * @param policyIds: Polizas.
	 * @return PlanBook Planes y cuotas por poliza.
	 */
	private static PlanBook loadPlans(Set<Id> policyIds) {
		PlanBook book = new PlanBook();
		for (PaymentPlan__c plan : [
			SELECT Id, insurancePolicy__c, planStatus__c
			FROM PaymentPlan__c
			WHERE
				insurancePolicy__c IN :policyIds
				AND planStatus__c != :PLAN_STATUS_REPLACED
			ORDER BY CreatedDate DESC
		]) {
			book.addPlan(plan);
		}
		if (book.planIds().isEmpty()) {
			return book;
		}
		for (PaymentPlanInstallment__c installment : [
			SELECT
				Id,
				paymentPlan__c,
				paymentPlan__r.insurancePolicy__c,
				dueDate__c,
				sequenceNumber__c,
				installmentStatus__c
			FROM PaymentPlanInstallment__c
			WHERE paymentPlan__c IN :book.planIds()
		]) {
			book.addInstallment(installment);
		}
		return book;
	}

	private static Date dayOf(Datetime value) {
		return value == null ? null : value.dateGmt();
	}

	private static String formatDate(Date value) {
		return String.valueOf(value.day()).leftPad(2, '0') +
			'/' +
			String.valueOf(value.month()).leftPad(2, '0') +
			'/' +
			value.year();
	}

	/**
	 * @description: Planes y cuotas de las polizas que se estan revisando.
	 */
	private class PlanBook {
		private Map<Id, List<PaymentPlan__c>> plansByPolicy = new Map<Id, List<PaymentPlan__c>>();
		private Map<Id, List<PaymentPlanInstallment__c>> installmentsByPolicy = new Map<Id, List<PaymentPlanInstallment__c>>();
		private Map<Id, Decimal> maxSequenceByPlan = new Map<Id, Decimal>();
		private Map<Id, Integer> countByPlan = new Map<Id, Integer>();

		void addPlan(PaymentPlan__c plan) {
			if (!plansByPolicy.containsKey(plan.insurancePolicy__c)) {
				plansByPolicy.put(plan.insurancePolicy__c, new List<PaymentPlan__c>());
			}
			plansByPolicy.get(plan.insurancePolicy__c).add(plan);
		}

		Set<Id> planIds() {
			Set<Id> ids = new Set<Id>();
			for (List<PaymentPlan__c> plans : plansByPolicy.values()) {
				for (PaymentPlan__c plan : plans) {
					ids.add(plan.Id);
				}
			}
			return ids;
		}

		void addInstallment(PaymentPlanInstallment__c installment) {
			Id policyId = installment.paymentPlan__r.insurancePolicy__c;
			if (!installmentsByPolicy.containsKey(policyId)) {
				installmentsByPolicy.put(
					policyId,
					new List<PaymentPlanInstallment__c>()
				);
			}
			installmentsByPolicy.get(policyId).add(installment);

			Id planId = installment.paymentPlan__c;
			countByPlan.put(
				planId,
				(countByPlan.containsKey(planId) ? countByPlan.get(planId) : 0) + 1
			);
			Decimal sequence = installment.sequenceNumber__c == null
				? 0
				: installment.sequenceNumber__c;
			if (
				!maxSequenceByPlan.containsKey(planId) ||
				sequence > maxSequenceByPlan.get(planId)
			) {
				maxSequenceByPlan.put(planId, sequence);
			}
		}

		/**
		 * El plan al que se añaden las cuotas: el activo o, si no hay ninguno, el completado mas
		 * reciente. Un cancelado o suspendido no recibe cuotas.
		 */
		PaymentPlan__c targetPlan(Id policyId) {
			PaymentPlan__c completed;
			for (PaymentPlan__c plan : plansOf(policyId)) {
				if (PLAN_STATUS_ACTIVE.equals(plan.planStatus__c)) {
					return plan;
				}
				if (
					completed == null && PLAN_STATUS_COMPLETED.equals(plan.planStatus__c)
				) {
					completed = plan;
				}
			}
			return completed;
		}

		Boolean hasSeveralActivePlans(Id policyId) {
			Integer active = 0;
			for (PaymentPlan__c plan : plansOf(policyId)) {
				if (PLAN_STATUS_ACTIVE.equals(plan.planStatus__c)) {
					active++;
				}
			}
			return active > 1;
		}

		/** Si algun plan no reemplazado tiene una cuota no cancelada que vence dentro del año. */
		Boolean hasLiveInstallmentIn(Id policyId, Date fromDay, Date toDay) {
			List<PaymentPlanInstallment__c> installments = installmentsByPolicy.get(
				policyId
			);
			if (installments == null) {
				return false;
			}
			for (PaymentPlanInstallment__c installment : installments) {
				if (
					installment.dueDate__c != null &&
					installment.dueDate__c >= fromDay &&
					installment.dueDate__c < toDay &&
					!INSTALLMENT_STATUS_CANCELLED.equals(installment.installmentStatus__c)
				) {
					return true;
				}
			}
			return false;
		}

		Decimal maxSequence(Id planId) {
			return maxSequenceByPlan.containsKey(planId)
				? maxSequenceByPlan.get(planId)
				: 0;
		}

		Integer installmentCount(Id planId) {
			return countByPlan.containsKey(planId) ? countByPlan.get(planId) : 0;
		}

		private List<PaymentPlan__c> plansOf(Id policyId) {
			return plansByPolicy.containsKey(policyId)
				? plansByPolicy.get(policyId)
				: new List<PaymentPlan__c>();
		}
	}

	/**
	 * @description: Cuotas de un año de poliza listas para guardar.
	 */
	private class PreparedYear {
		InsurancePolicy policy;
		PaymentPlan__c plan;
		Date yearStart;
		List<PaymentPlanInstallment__c> installments = new List<PaymentPlanInstallment__c>();

		PreparedYear(InsurancePolicy policy, PaymentPlan__c plan, Date yearStart) {
			this.policy = policy;
			this.plan = plan;
			this.yearStart = yearStart;
		}
	}
}
