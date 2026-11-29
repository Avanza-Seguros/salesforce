/**
 *   @name: PolicyCollectionSummaryService
 *   @version: 1.0
 *   @creation date: 12/06/2026
 *   @author: Javier Torres - Volestra
 *   @description: Mantiene el resumen operativo de cobranza en InsurancePolicy a partir
 *                 del plan de pagos vigente y sus cuotas. Escribe los campos estandar
 *                 PaidToDate (pagada hasta) y PaymentDueDate (proxima fecha estandar: se
 *                 mantiene al dia con la proxima cuota pero nunca se vacia, por la regla
 *                 PremiumFieldsRequired) y los campos custom collectionNextDueDate__c
 *                 (proxima fecha precisa, que si queda vacia al completar el plan) y
 *                 collectionPaymentStatus__c (estado de pago). La frecuencia
 *                 vigente se refleja en el estandar PremiumFrequency, que ya se mantiene
 *                 actualizado por el cambio de frecuencia, por lo que no se escribe aqui.
 *                 No es la fuente de verdad: solo refleja el estado del modulo de pagos.
 */
public with sharing class PolicyCollectionSummaryService {
	private static final String PLAN_STATUS_ACTIVE = 'Activo';
	private static final String PLAN_STATUS_COMPLETED = 'Completado';
	private static final String PLAN_STATUS_REPLACED = 'Reemplazado';

	private static final String INSTALLMENT_STATUS_RECONCILED = 'Conciliado';
	private static final Set<String> OPEN_INSTALLMENT_STATUSES = new Set<String>{
		'Pendiente',
		'Vencido'
	};

	private static final String PAYMENT_STATUS_NONE = 'Sin pago';
	private static final String PAYMENT_STATUS_CURRENT = 'Al dia';
	private static final String PAYMENT_STATUS_OVERDUE = 'Vencido';
	private static final String PAYMENT_STATUS_COMPLETED = 'Completado';
	private static final List<String> LIVE_POLICY_STATUSES = new List<String>{
		'Inicial',
		'Vigente'
	};

	// Fuerza el fallo del guardado de estas polizas para probar que el fallo queda registrado y no
	// detiene a las demas. Vaciar un campo obligatorio produce un fallo de plataforma devuelto
	// como resultado, que es exactamente el caso que hay que registrar.
	@TestVisible
	private static Set<Id> failForTest = new Set<Id>();

	/**
	 * @creation date: 12/06/2026
	 * @author: Javier Torres - Volestra
	 * @description: Recalcula y actualiza el resumen de cobranza de las polizas indicadas
	 *               a partir de su plan (cualquiera menos un Reemplazado) y sus cuotas.
	 *               Si una poliza no tiene plan, deja el resumen en "Sin pago" con fechas
	 *               vacias. Guarda poliza por poliza, asi que una que falle no detiene a las
	 *               demas y su fallo queda registrado.
	 * @param policyIds: IDs de InsurancePolicy a recalcular.
	 * @return
	 */
	public static void recalculate(Set<Id> policyIds) {
		if (policyIds == null || policyIds.isEmpty()) {
			return;
		}

		Map<Id, PaymentPlan__c> vigentePlanByPolicy = selectVigentePlanByPolicy(
			policyIds
		);

		Set<Id> planIds = new Set<Id>();
		for (PaymentPlan__c plan : vigentePlanByPolicy.values()) {
			planIds.add(plan.Id);
		}
		Map<Id, List<PaymentPlanInstallment__c>> installmentsByPlan = loadInstallmentsByPlan(
			planIds
		);

		Date today = Date.today();
		Map<Id, Date> premiumPaymentEndByPolicy = selectPremiumPaymentEnds(
			policyIds
		);
		List<InsurancePolicy> toUpdate = new List<InsurancePolicy>();

		for (Id policyId : policyIds) {
			PaymentPlan__c plan = vigentePlanByPolicy.get(policyId);
			InsurancePolicy pol = new InsurancePolicy(Id = policyId);

			if (plan == null) {
				pol.PaidToDate = null;
				pol.collectionNextDueDate__c = null;
				pol.collectionPaymentStatus__c = PAYMENT_STATUS_NONE;
				toUpdate.add(pol);
				continue;
			}

			SummaryResult result = summarize(
				plan,
				installmentsByPlan.get(plan.Id),
				today,
				premiumPaymentEndByPolicy.get(policyId)
			);
			pol.PaidToDate = result.paidThroughDate;
			pol.collectionNextDueDate__c = result.nextDueDate;
			pol.collectionPaymentStatus__c = result.paymentStatus;
			// PaymentDueDate (estandar) sigue a la proxima cuota. Cuando ya no hay ninguna
			// abierta queda en el ULTIMO vencimiento del plan, que es lo que se leia al
			// terminar de pagar; nunca se vacia, porque la regla PremiumFieldsRequired lo
			// exige en las polizas operativas.
			Date dueDate = result.nextDueDate != null
				? result.nextDueDate
				: result.lastDueDate;
			if (dueDate != null) {
				pol.PaymentDueDate = PolicyStatusService.mexicoMidnight(dueDate);
			}
			toUpdate.add(pol);
		}

		if (toUpdate.isEmpty()) {
			return;
		}
		// Poliza por poliza: una que no se pueda guardar (por ejemplo, una antigua a la que le
		// faltan los datos de prima que hoy exige la regla de validacion) no puede impedir que las
		// demas queden al dia, ni tumbar el cobro que disparo el recalculo.
		if (Test.isRunningTest() && !failForTest.isEmpty()) {
			for (InsurancePolicy pol : toUpdate) {
				if (failForTest.contains(pol.Id)) {
					pol.Name = null;
				}
			}
		}
		// Este guardado mueve PaymentDueDate a la proxima cuota: es el motor siguiendo al plan,
		// no alguien corrigiendo la poliza, asi que no debe rehacer el plan (KAN-446).
		List<Database.SaveResult> results;
		PaymentPlanRegenerationService.suspend();
		try {
			results = Database.update(toUpdate, false);
		} finally {
			PaymentPlanRegenerationService.resume();
		}
		for (Integer i = 0; i < results.size(); i++) {
			if (results[i].isSuccess()) {
				continue;
			}
			List<String> errors = new List<String>();
			for (Database.Error error : results[i].getErrors()) {
				errors.add(error.getMessage());
			}
			CobranzaLog.error(
					CobranzaLog.STAGE_CUOTA,
					CobranzaLog.EVENT_POLICY_SUMMARY_FAILED,
					'No se pudo actualizar el resumen de cobranza de la póliza. Motivo: ' +
					String.join(errors, '; ')
				)
				.onRecord(toUpdate[i].Id);
		}
		AppLogger.flush();
	}

	/**
	 * @creation date: 12/06/2026
	 * @author: Javier Torres - Volestra
	 * @description: Selecciona el plan del que sale el resumen. Solo descarta los REEMPLAZADOS:
	 *               sus cuotas se volvieron a crear en el plan que los sustituyo y contarlas seria
	 *               contarlas dos veces. Un plan CANCELADO si cuenta: la aseguradora canceló la
	 *               poliza y por eso dejo de deberse lo que faltaba, pero lo que se pago antes
	 *               sigue siendo cierto y tiene que verse. Prefiere el Activo y, en su defecto, el
	 *               mas reciente.
	 * @param policyIds: IDs de InsurancePolicy.
	 * @return Mapa de policyId al PaymentPlan__c vigente.
	 */
	private static Map<Id, PaymentPlan__c> selectVigentePlanByPolicy(
		Set<Id> policyIds
	) {
		Map<Id, PaymentPlan__c> result = new Map<Id, PaymentPlan__c>();
		for (PaymentPlan__c plan : [
			SELECT Id, insurancePolicy__c, planStatus__c
			FROM PaymentPlan__c
			WHERE
				insurancePolicy__c IN :policyIds
				AND planStatus__c != :PLAN_STATUS_REPLACED
			ORDER BY CreatedDate DESC
		]) {
			Id policyId = plan.insurancePolicy__c;
			PaymentPlan__c chosen = result.get(policyId);
			if (chosen == null) {
				result.put(policyId, plan);
			} else if (
				PLAN_STATUS_ACTIVE.equals(plan.planStatus__c) &&
				!PLAN_STATUS_ACTIVE.equals(chosen.planStatus__c)
			) {
				result.put(policyId, plan);
			}
		}
		return result;
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Fin del pago de primas de las polizas de largo plazo vigentes. Solo esas
	 *               aparecen en el mapa: en las demas el resumen se calcula como siempre.
	 * @param policyIds: IDs de InsurancePolicy.
	 * @return Mapa de policyId a su fin del pago de primas.
	 */
	private static Map<Id, Date> selectPremiumPaymentEnds(Set<Id> policyIds) {
		Map<Id, Date> result = new Map<Id, Date>();
		for (InsurancePolicy policy : [
			SELECT Id, premiumPaymentEndDate__c
			FROM InsurancePolicy
			WHERE
				Id IN :policyIds
				AND premiumPaymentEndDate__c != NULL
				AND Status IN :LIVE_POLICY_STATUSES
		]) {
			result.put(policy.Id, policy.premiumPaymentEndDate__c);
		}
		return result;
	}

	/**
	 * @creation date: 12/06/2026
	 * @author: Javier Torres - Volestra
	 * @description: Carga las cuotas de los planes indicados agrupadas por plan.
	 * @param planIds: IDs de PaymentPlan__c.
	 * @return Mapa de planId a lista de cuotas.
	 */
	private static Map<Id, List<PaymentPlanInstallment__c>> loadInstallmentsByPlan(
		Set<Id> planIds
	) {
		Map<Id, List<PaymentPlanInstallment__c>> result = new Map<Id, List<PaymentPlanInstallment__c>>();
		if (planIds.isEmpty()) {
			return result;
		}
		for (PaymentPlanInstallment__c inst : [
			SELECT Id, paymentPlan__c, dueDate__c, installmentStatus__c
			FROM PaymentPlanInstallment__c
			WHERE paymentPlan__c IN :planIds
		]) {
			if (!result.containsKey(inst.paymentPlan__c)) {
				result.put(inst.paymentPlan__c, new List<PaymentPlanInstallment__c>());
			}
			result.get(inst.paymentPlan__c).add(inst);
		}
		return result;
	}

	/**
	 * @creation date: 12/06/2026
	 * @author: Javier Torres - Volestra
	 * @description: Calcula el resumen (pagada hasta, proxima fecha y estado) del plan
	 *               vigente. "Pagada hasta" = vencimiento mas alto entre cuotas
	 *               Conciliado; "proxima fecha" = vencimiento mas bajo entre cuotas
	 *               abiertas; "ultimo vencimiento" = el mas alto entre las que se debieron,
	 *               para dejar ahi la fecha de pago cuando ya no queda ninguna abierta;
	 *               estado: Completado si el plan lo esta; Vencido si hay
	 *               cuota abierta con vencimiento pasado; Al dia si hay alguna conciliada
	 *               y nada vencido; Sin pago si no hay ninguna conciliada.
	 *               Una poliza de largo plazo con años de pago por delante no esta Completado
	 *               aunque su plan lo este: pago lo que se le ha pedido hasta hoy y las cuotas del
	 *               año siguiente se añaden antes de su aniversario. Esta Al dia.
	 * @param plan: Plan vigente.
	 * @param installments: Cuotas del plan, o null.
	 * @param today: Fecha de referencia para determinar vencidos.
	 * @param premiumPaymentEnd: Fin del pago de primas de una poliza de largo plazo, o null.
	 * @return SummaryResult con los valores calculados.
	 */
	private static SummaryResult summarize(
		PaymentPlan__c plan,
		List<PaymentPlanInstallment__c> installments,
		Date today,
		Date premiumPaymentEnd
	) {
		SummaryResult result = new SummaryResult();
		Boolean hasReconciled = false;
		Boolean hasOverdue = false;

		if (installments != null) {
			for (PaymentPlanInstallment__c inst : installments) {
				String status = inst.installmentStatus__c;
				Boolean counted =
					INSTALLMENT_STATUS_RECONCILED.equals(status) ||
					OPEN_INSTALLMENT_STATUSES.contains(status);
				if (
					counted &&
					inst.dueDate__c != null &&
					(result.lastDueDate == null ||
					inst.dueDate__c > result.lastDueDate)
				) {
					result.lastDueDate = inst.dueDate__c;
				}
				if (INSTALLMENT_STATUS_RECONCILED.equals(status)) {
					hasReconciled = true;
					if (
						inst.dueDate__c != null &&
						(result.paidThroughDate == null ||
						inst.dueDate__c > result.paidThroughDate)
					) {
						result.paidThroughDate = inst.dueDate__c;
					}
				} else if (OPEN_INSTALLMENT_STATUSES.contains(status)) {
					if (
						inst.dueDate__c != null &&
						(result.nextDueDate == null ||
						inst.dueDate__c < result.nextDueDate)
					) {
						result.nextDueDate = inst.dueDate__c;
					}
					if (inst.dueDate__c != null && inst.dueDate__c < today) {
						hasOverdue = true;
					}
				}
			}
		}

		Boolean premiumYearsAhead =
			premiumPaymentEnd != null &&
			premiumPaymentEnd > today;
		if (PLAN_STATUS_COMPLETED.equals(plan.planStatus__c)) {
			result.paymentStatus = premiumYearsAhead
				? PAYMENT_STATUS_CURRENT
				: PAYMENT_STATUS_COMPLETED;
		} else if (hasOverdue) {
			result.paymentStatus = PAYMENT_STATUS_OVERDUE;
		} else if (hasReconciled) {
			result.paymentStatus = PAYMENT_STATUS_CURRENT;
		} else {
			result.paymentStatus = PAYMENT_STATUS_NONE;
		}
		return result;
	}

	private class SummaryResult {
		Date paidThroughDate;
		Date nextDueDate;
		Date lastDueDate;
		String paymentStatus;
	}
}
