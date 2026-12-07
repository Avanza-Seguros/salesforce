/**
 *   @name: EstimatedInstallmentAdoptionService
 *   @version: 1.0
 *   @creation date: 28/11/2026
 *   @author: Javier Torres - Volestra
 *   @description: Una cuota estimada es una que Salesforce calculo con la prima y la forma de pago
 *                 porque la aseguradora todavia no habia emitido su recibo (las del año siguiente de
 *                 una poliza de largo plazo y las de los periodos sin recibo de la carga). Cuando
 *                 llega el recibo de la aseguradora para esa cuota -emitido o ya cobrado-, la
 *                 aseguradora es la fuente de la verdad: la cuota toma su numero de recibo, su
 *                 importe y su vencimiento y deja de ser estimada. Asi el cobro concilia completo
 *                 aunque la prima del año haya cambiado.
 *                 Solo cambia cuotas estimadas y abiertas, y solo si el recibo esta ligado a ella
 *                 con una señal fuerte (su numero de cuota o su vencimiento): una cuota elegida solo
 *                 por el importe no se reescribe. El primer recibo que llega es el que manda; uno
 *                 posterior para la misma cuota ya la encuentra con su recibo y no la cambia.
 */
public with sharing class EstimatedInstallmentAdoptionService {
	private static final Set<String> OPEN_INSTALLMENT_STATUSES = new Set<String>{
		'Pendiente',
		'Vencido'
	};
	private static final Set<String> CLOSED_INSTALLMENT_STATUSES = new Set<String>{
		'Cancelado',
		'Condonado'
	};

	// Fuerza el fallo del guardado de estas cuotas para probar que el fallo queda registrado y no
	// detiene a las demas.
	@TestVisible
	private static Set<Id> failForTest = new Set<Id>();

	/**
	 * @creation date: 28/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Aplica a cada cuota estimada el recibo de la aseguradora que se acaba de
	 *               identificar con ella.
	 * @param payments: Pagos y cobros programados, en el orden en que llegaron, con los datos de
	 *                  su recibo (numero, numero de cuota, importe y vencimiento).
	 * @param candidateByPayment: Cuota que se le acaba de asignar a cada pago.
	 * @return Set<Id> Cuotas que tomaron el recibo.
	 */
	public static Set<Id> adoptCarrierReceipts(
		List<InboundInsurancePayment__c> payments,
		Map<Id, Id> candidateByPayment
	) {
		Set<Id> adopted = new Set<Id>();
		if (
			payments == null ||
			candidateByPayment == null ||
			candidateByPayment.isEmpty()
		) {
			return adopted;
		}

		Map<Id, PaymentPlanInstallment__c> estimatedById = loadOpenEstimated(
			new Set<Id>(candidateByPayment.values())
		);
		if (estimatedById.isEmpty()) {
			return adopted;
		}
		Map<Id, Set<String>> receiptsByPlan = receiptsAlreadyInPlans(
			estimatedById.values()
		);

		List<PaymentPlanInstallment__c> updates = new List<PaymentPlanInstallment__c>();
		Map<Id, String> messageByInstallment = new Map<Id, String>();
		Map<Id, Id> paymentByInstallment = new Map<Id, Id>();

		for (InboundInsurancePayment__c payment : payments) {
			PaymentPlanInstallment__c inst = estimatedById.get(
				candidateByPayment.get(payment.Id)
			);
			if (inst == null || paymentByInstallment.containsKey(inst.Id)) {
				continue;
			}
			if (!canAdopt(payment, inst, receiptsByPlan.get(inst.paymentPlan__c))) {
				continue;
			}

			String receipt = String.isBlank(payment.sourceReceiptNumber__c)
				? null
				: payment.sourceReceiptNumber__c.trim();
			Date dueDate = payment.sourceDueDate__c != null
				? payment.sourceDueDate__c
				: inst.dueDate__c;
			PaymentPlanInstallment__c upd = new PaymentPlanInstallment__c(
				Id = inst.Id,
				expectedAmount__c = payment.sourceAmount__c,
				dueDate__c = dueDate,
				isEstimated__c = false
			);
			if (receipt != null) {
				upd.carrierReceiptNumber__c = receipt;
			}
			if (Test.isRunningTest() && failForTest.contains(inst.Id)) {
				upd.installmentStatus__c = 'Estado inexistente';
			}
			updates.add(upd);
			paymentByInstallment.put(inst.Id, payment.Id);
			messageByInstallment.put(
				inst.Id,
				'La cuota estimada ' +
					inst.Name +
					' toma el recibo ' +
					(receipt == null ? 'sin número' : receipt) +
					' de la aseguradora: importe ' +
					shown(inst.expectedAmount__c) +
					' → ' +
					shown(payment.sourceAmount__c) +
					', vencimiento ' +
					shown(inst.dueDate__c) +
					' → ' +
					shown(dueDate) +
					'.'
			);
		}

		if (updates.isEmpty()) {
			return adopted;
		}

		Database.SaveResult[] results = Database.update(updates, false);
		for (Integer i = 0; i < results.size(); i++) {
			Id installmentId = updates[i].Id;
			Id paymentId = paymentByInstallment.get(installmentId);
			if (results[i].isSuccess()) {
				adopted.add(installmentId);
				CobranzaLog.info(
						CobranzaLog.STAGE_CUOTA_CANDIDATA,
						CobranzaLog.EVENT_ESTIMATED_INSTALLMENT_ADOPTED,
						messageByInstallment.get(installmentId)
					)
					.onInbound(paymentId);
				continue;
			}
			List<String> errors = new List<String>();
			for (Database.Error error : results[i].getErrors()) {
				errors.add(error.getMessage());
			}
			CobranzaLog.error(
					CobranzaLog.STAGE_CUOTA_CANDIDATA,
					CobranzaLog.EVENT_ESTIMATED_INSTALLMENT_ADOPTION_FAILED,
					'La cuota estimada no pudo tomar el recibo de la aseguradora; sigue con su estimación. Motivo: ' +
					String.join(errors, '; ')
				)
				.onInbound(paymentId);
		}

		refreshPlanAmounts(estimatedById, adopted);
		AppLogger.flush();
		return adopted;
	}

	/**
	 * @creation date: 28/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Un recibo puede corregir la cuota si trae un importe positivo (una devolucion
	 *               no es un recibo), esta ligado a ella por su numero de cuota o por su
	 *               vencimiento, y su numero no esta ya en otra cuota del mismo plan.
	 * @param payment: Pago o cobro programado.
	 * @param inst: Cuota estimada que se le asigno.
	 * @param receiptsInPlan: Numeros de recibo que ya tienen las cuotas del plan.
	 * @return Boolean Si la cuota puede tomar el recibo.
	 */
	private static Boolean canAdopt(
		InboundInsurancePayment__c payment,
		PaymentPlanInstallment__c inst,
		Set<String> receiptsInPlan
	) {
		if (payment.sourceAmount__c == null || payment.sourceAmount__c <= 0) {
			return false;
		}
		if (
			String.isNotBlank(payment.sourceReceiptNumber__c) &&
			receiptsInPlan != null &&
			receiptsInPlan.contains(payment.sourceReceiptNumber__c.trim())
		) {
			return false;
		}
		Decimal paymentNumber = InboundInstallmentCandidateQueueable.installmentNumberIn(
			payment.sourceInstallmentNumber__c
		);
		Boolean sameNumber =
			paymentNumber != null &&
			inst.carrierInstallmentNumber__c != null &&
			paymentNumber == inst.carrierInstallmentNumber__c;
		Boolean sameDueDate =
			payment.sourceDueDate__c != null &&
			payment.sourceDueDate__c == inst.dueDate__c;
		return sameNumber || sameDueDate;
	}

	private static Map<Id, PaymentPlanInstallment__c> loadOpenEstimated(
		Set<Id> installmentIds
	) {
		installmentIds.remove(null);
		if (installmentIds.isEmpty()) {
			return new Map<Id, PaymentPlanInstallment__c>();
		}
		return new Map<Id, PaymentPlanInstallment__c>(
			[
				SELECT
					Id,
					Name,
					paymentPlan__c,
					paymentPlan__r.insurancePolicy__c,
					dueDate__c,
					expectedAmount__c,
					carrierInstallmentNumber__c,
					carrierReceiptNumber__c
				FROM PaymentPlanInstallment__c
				WHERE
					Id IN :installmentIds
					AND isEstimated__c = TRUE
					AND installmentStatus__c IN :OPEN_INSTALLMENT_STATUSES
			]
		);
	}

	/** Numeros de recibo que ya tienen las cuotas de los planes de estas cuotas. */
	private static Map<Id, Set<String>> receiptsAlreadyInPlans(
		List<PaymentPlanInstallment__c> installments
	) {
		Set<Id> planIds = new Set<Id>();
		for (PaymentPlanInstallment__c inst : installments) {
			planIds.add(inst.paymentPlan__c);
		}
		Map<Id, Set<String>> result = new Map<Id, Set<String>>();
		for (PaymentPlanInstallment__c inst : [
			SELECT paymentPlan__c, carrierReceiptNumber__c
			FROM PaymentPlanInstallment__c
			WHERE paymentPlan__c IN :planIds AND carrierReceiptNumber__c != NULL
		]) {
			if (!result.containsKey(inst.paymentPlan__c)) {
				result.put(inst.paymentPlan__c, new Set<String>());
			}
			result.get(inst.paymentPlan__c).add(inst.carrierReceiptNumber__c.trim());
		}
		return result;
	}

	/**
	 * @creation date: 28/11/2026
	 * @author: Javier Torres - Volestra
	 * @description: Pone al dia el importe de los planes cuyas cuotas tomaron un recibo, para que
	 *               siga diciendo lo que el plan cobra: en una poliza de largo plazo, la suma de las
	 *               cuotas vivas de su ultimo año de poliza (lo que compara la marca de prima
	 *               desalineada); en una anual, la suma de todas sus cuotas vivas. Si el recibo es de
	 *               un año que ya no es el ultimo del plan, el importe no cambia.
	 * @param estimatedById: Cuotas estimadas evaluadas.
	 * @param adopted: Las que tomaron el recibo.
	 * @return
	 */
	private static void refreshPlanAmounts(
		Map<Id, PaymentPlanInstallment__c> estimatedById,
		Set<Id> adopted
	) {
		if (adopted.isEmpty()) {
			return;
		}
		Map<Id, Set<Id>> adoptedByPlan = new Map<Id, Set<Id>>();
		Set<Id> policyIds = new Set<Id>();
		for (Id installmentId : adopted) {
			PaymentPlanInstallment__c inst = estimatedById.get(installmentId);
			if (!adoptedByPlan.containsKey(inst.paymentPlan__c)) {
				adoptedByPlan.put(inst.paymentPlan__c, new Set<Id>());
			}
			adoptedByPlan.get(inst.paymentPlan__c).add(installmentId);
			policyIds.add(inst.paymentPlan__r.insurancePolicy__c);
		}

		Map<Id, InsurancePolicy> policiesById = new Map<Id, InsurancePolicy>(
			[
				SELECT Id, EffectiveDate, premiumPaymentEndDate__c
				FROM InsurancePolicy
				WHERE Id IN :policyIds
			]
		);
		Map<Id, List<PaymentPlanInstallment__c>> liveByPlan = new Map<Id, List<PaymentPlanInstallment__c>>();
		Map<Id, Id> policyByPlan = new Map<Id, Id>();
		for (PaymentPlanInstallment__c inst : [
			SELECT
				Id,
				paymentPlan__c,
				paymentPlan__r.insurancePolicy__c,
				dueDate__c,
				expectedAmount__c
			FROM PaymentPlanInstallment__c
			WHERE
				paymentPlan__c IN :adoptedByPlan.keySet()
				AND installmentStatus__c NOT IN :CLOSED_INSTALLMENT_STATUSES
		]) {
			if (!liveByPlan.containsKey(inst.paymentPlan__c)) {
				liveByPlan.put(
					inst.paymentPlan__c,
					new List<PaymentPlanInstallment__c>()
				);
			}
			liveByPlan.get(inst.paymentPlan__c).add(inst);
			policyByPlan.put(
				inst.paymentPlan__c,
				inst.paymentPlan__r.insurancePolicy__c
			);
		}

		List<PaymentPlan__c> plans = new List<PaymentPlan__c>();
		for (Id planId : liveByPlan.keySet()) {
			InsurancePolicy policy = policiesById.get(policyByPlan.get(planId));
			Decimal total = policy != null &&
				policy.premiumPaymentEndDate__c != null &&
				policy.EffectiveDate != null
				? lastPolicyYearTotal(
						liveByPlan.get(planId),
						adoptedByPlan.get(planId),
						policy.EffectiveDate.dateGmt()
				  )
				: sumOf(liveByPlan.get(planId));
			if (total != null) {
				plans.add(
					new PaymentPlan__c(Id = planId, expectedTotalAmount__c = total)
				);
			}
		}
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
					CobranzaLog.STAGE_CUOTA_CANDIDATA,
					CobranzaLog.EVENT_ESTIMATED_INSTALLMENT_ADOPTION_FAILED,
					'Las cuotas tomaron el recibo, pero no se pudo poner al día el importe del plan. Motivo: ' +
					String.join(errors, '; ')
				)
				.onRecord(plans[i].Id);
		}
	}

	/**
	 * Suma de las cuotas vivas del ultimo año de poliza del plan (de aniversario a aniversario del
	 * inicio), o null si ninguna cuota que tomo recibo cae en ese año.
	 */
	private static Decimal lastPolicyYearTotal(
		List<PaymentPlanInstallment__c> live,
		Set<Id> adoptedInPlan,
		Date start
	) {
		Date lastDue;
		for (PaymentPlanInstallment__c inst : live) {
			if (
				inst.dueDate__c != null &&
				(lastDue == null ||
				inst.dueDate__c > lastDue)
			) {
				lastDue = inst.dueDate__c;
			}
		}
		if (lastDue == null) {
			return null;
		}
		Integer years = lastDue.year() - start.year();
		if (start.addYears(years) > lastDue) {
			years--;
		}
		Date yearStart = start.addYears(years);
		Date yearEnd = start.addYears(years + 1);

		Decimal total = 0;
		Boolean touchesLastYear = false;
		for (PaymentPlanInstallment__c inst : live) {
			if (
				inst.dueDate__c == null ||
				inst.dueDate__c < yearStart ||
				inst.dueDate__c >= yearEnd
			) {
				continue;
			}
			total += inst.expectedAmount__c == null ? 0 : inst.expectedAmount__c;
			touchesLastYear = touchesLastYear || adoptedInPlan.contains(inst.Id);
		}
		return touchesLastYear ? total : null;
	}

	private static String shown(Decimal amount) {
		return amount == null ? 'sin importe' : String.valueOf(amount.setScale(2));
	}

	private static String shown(Date day) {
		return day == null ? 'sin fecha' : day.format();
	}

	private static Decimal sumOf(List<PaymentPlanInstallment__c> live) {
		Decimal total = 0;
		for (PaymentPlanInstallment__c inst : live) {
			total += inst.expectedAmount__c == null ? 0 : inst.expectedAmount__c;
		}
		return total;
	}
}
