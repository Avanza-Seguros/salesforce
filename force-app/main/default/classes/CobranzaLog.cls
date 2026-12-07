/**
 *   @name: CobranzaLog
 *   @version: 1.0
 *   @creation date: 29/07/2026
 *   @author: Javier Torres - Volestra
 *   @description: Catalogo de etapas y codigos de evento del modulo de cobranza para el
 *                 registro de aplicacion (H200).
 *                 El objeto AppLog__c mantiene etapa y codigo como texto libre a proposito:
 *                 un catalogo restringido a nivel de organizacion obligaria a mantener un
 *                 valor por cada etapa de cada dominio. Cada modulo define los suyos aqui,
 *                 de modo que los textos no queden dispersos por el codigo y un cambio de
 *                 nombre se haga en un solo lugar.
 *                 Las ETAPAS son ademas los valores del picklist pipelineStage__c del pago
 *                 inbound: deben coincidir exactamente con ese catalogo.
 *                 Convencion: etapas en espanol -las lee soporte-; codigos de evento en
 *                 ingles y mayusculas -se usan para agrupar y reportar-.
 */
public with sharing class CobranzaLog {
	// --- Etapas del pipeline (espejo del picklist pipelineStage__c) ---
	public static final String STAGE_RECEPCION = 'Recepcion';
	public static final String STAGE_NORMALIZACION = 'Normalizacion';
	public static final String STAGE_POLIZA_CANDIDATA = 'Poliza candidata';
	public static final String STAGE_CUOTA_CANDIDATA = 'Cuota candidata';
	public static final String STAGE_REGLAS = 'Reglas de conciliacion';
	public static final String STAGE_SCORE = 'Score de confianza';
	public static final String STAGE_CONCILIACION = 'Conciliacion';
	public static final String STAGE_RECIBO = 'Recibo generado';
	public static final String STAGE_CUOTA = 'Cuota actualizada';
	public static final String STAGE_OPORTUNIDAD = 'Oportunidad';

	// Etapa de operacion, NO del pipeline: la reversa no es un paso del motor sino una accion
	// posterior sobre un cobro ya procesado. Por eso no figura en el picklist pipelineStage__c.
	public static final String STAGE_REVERSA = 'Reversa';
	// Devoluciones y anulaciones de la aseguradora (importes negativos). No recorren el
	// circuito de conciliacion: tienen su propio proceso.
	public static final String STAGE_DEVOLUCION = 'Devolucion';
	// Cambios del estado operativo de la poliza (primer pago y fin de vigencia).
	public static final String STAGE_ESTADO_POLIZA = 'Estado de poliza';
	// Canal de polizas: recepcion de las comunicaciones de poliza de la aseguradora.
	public static final String STAGE_RECEPCION_POLIZAS = 'Recepcion de polizas';
	// No se pudo guardar una comunicacion de poliza; las demas del envio si se guardaron.
	public static final String EVENT_POLICY_INBOUND_WRITE_FAILED = 'POLICY_INBOUND_WRITE_FAILED';
	// Fallo no previsto en el endpoint de polizas: se deshizo todo lo que el envio habia escrito.
	public static final String EVENT_POLICY_ENDPOINT_FAILED = 'POLICY_ENDPOINT_FAILED';
	// Los datos de una comunicacion de poliza se aplicaron a la poliza.
	public static final String EVENT_POLICY_DATA_APPLIED = 'POLICY_DATA_APPLIED';
	// No se pudo guardar la poliza con los datos comunicados: la comunicacion va a revision.
	public static final String EVENT_POLICY_DATA_APPLY_FAILED = 'POLICY_DATA_APPLY_FAILED';
	// Otro proceso ya estaba aplicando esas comunicaciones: esta aplicacion se omite.
	public static final String EVENT_POLICY_APPLY_BUSY = 'POLICY_APPLY_BUSY';
	// Forma de pago o ramo comunicados sin equivalencia: la poliza conserva el valor que tenia.
	public static final String EVENT_CARRIER_FREQUENCY_UNMAPPED = 'CARRIER_FREQUENCY_UNMAPPED';
	public static final String EVENT_CARRIER_BRANCH_UNMAPPED = 'CARRIER_BRANCH_UNMAPPED';
	// Correcciones del plan de pagos de una poliza que todavia no cobro nada.
	public static final String STAGE_PLAN_PAGOS = 'Plan de pagos';
	// El plan sin cobros se rehizo con la frecuencia, la prima o la fecha nuevas de la poliza.
	public static final String EVENT_PAYMENT_PLAN_REGENERATED = 'PAYMENT_PLAN_REGENERATED';
	// No se pudo rehacer el plan de una poliza; las demas del lote si se rehicieron.
	public static final String EVENT_PAYMENT_PLAN_REGENERATION_FAILED = 'PAYMENT_PLAN_REGENERATION_FAILED';
	// La prima de una poliza que ya cobro dejo de coincidir con la del plan: se marca.
	public static final String EVENT_PLAN_PREMIUM_MISMATCH = 'PLAN_PREMIUM_MISMATCH';
	// La prima y el plan vuelven a coincidir: se quita la marca.
	public static final String EVENT_PLAN_PREMIUM_MISMATCH_CLEARED = 'PLAN_PREMIUM_MISMATCH_CLEARED';
	// No se pudo guardar la marca de una poliza; las demas del lote si se guardaron.
	public static final String EVENT_PLAN_PREMIUM_MISMATCH_FAILED = 'PLAN_PREMIUM_MISMATCH_FAILED';
	// Las cuotas de una flotilla se ligaron a sus incisos: plan repartido, altas o bajas.
	public static final String EVENT_INSTALLMENTS_BY_INCISO = 'INSTALLMENTS_BY_INCISO';
	// Una flotilla no se pudo repartir por inciso sola (plan con cobros o inciso sin prima).
	public static final String EVENT_INSTALLMENTS_BY_INCISO_REVIEW = 'INSTALLMENTS_BY_INCISO_REVIEW';
	// Fallo al ligar las cuotas de una flotilla a sus incisos; el guardado del bien sigue.
	public static final String EVENT_INSTALLMENTS_BY_INCISO_FAILED = 'INSTALLMENTS_BY_INCISO_FAILED';
	// Se añadieron al plan de una poliza de largo plazo las cuotas del año de poliza que empieza.
	public static final String EVENT_LONG_TERM_YEAR_PREPARED = 'LONG_TERM_YEAR_PREPARED';
	// Una poliza de largo plazo no recibio las cuotas de su año: sin plan, sin prima o forma de pago sin cuotas.
	public static final String EVENT_LONG_TERM_YEAR_SKIPPED = 'LONG_TERM_YEAR_SKIPPED';
	// Fallo al guardar las cuotas del año de una poliza de largo plazo; no queda ninguna a medias.
	public static final String EVENT_LONG_TERM_YEAR_FAILED = 'LONG_TERM_YEAR_FAILED';
	// Una cuota estimada tomo el recibo, el importe y el vencimiento que emitio la aseguradora.
	public static final String EVENT_ESTIMATED_INSTALLMENT_ADOPTED = 'ESTIMATED_INSTALLMENT_ADOPTED';
	// Una cuota estimada no pudo tomar el recibo de la aseguradora; sigue con su estimacion.
	public static final String EVENT_ESTIMATED_INSTALLMENT_ADOPTION_FAILED = 'ESTIMATED_INSTALLMENT_ADOPTION_FAILED';
	// No se pudo alinear la casilla Activa de un activo con el estado de su poliza.
	public static final String EVENT_POLICY_ASSET_SYNC_FAILED = 'POLICY_ASSET_SYNC_FAILED';
	// Datos de la poliza que se calculan a partir de sus bienes y asegurados.
	public static final String STAGE_DATOS_POLIZA = 'Datos de poliza';
	// No se pudo guardar el campo «Asegurado o bien» de una poliza; las demas si se guardaron.
	public static final String EVENT_INSURED_SUBJECT_FAILED = 'INSURED_SUBJECT_FAILED';
	// Termino el relleno del campo «Asegurado o bien» de las polizas existentes.
	public static final String EVENT_INSURED_SUBJECT_BACKFILLED = 'INSURED_SUBJECT_BACKFILLED';
	// La devolucion se aplico sola: anulo el recibo de una cuota o cancelo cuotas no pagadas.
	public static final String EVENT_REFUND_APPLIED = 'REFUND_APPLIED';
	// La devolucion no coincide exactamente con nada, o coincide con varias cosas: la decide
	// el analista.
	public static final String EVENT_REFUND_TO_REVIEW = 'REFUND_TO_REVIEW';
	// No se pudo aplicar la devolucion; se deshizo lo que alcanzo a hacer y queda en revision.
	public static final String EVENT_REFUND_FAILED = 'REFUND_FAILED';
	// Una devolucion ya aplicada volvio a llegar con otros datos. No se reaplica sola.
	public static final String EVENT_REFUND_RESENT_AFTER_APPLIED = 'REFUND_RESENT_AFTER_APPLIED';
	// El analista resolvio a mano una devolucion.
	public static final String EVENT_REFUND_RESOLVED = 'REFUND_RESOLVED_MANUALLY';

	// --- Codigos de evento: fallos al procesar un pago individual ---
	// Fallo al normalizar los datos del pago. El pago queda Rechazado.
	public static final String EVENT_NORMALIZATION_FAILED = 'NORMALIZATION_FAILED';
	// Fallo al resolver la poliza candidata del pago.
	public static final String EVENT_POLICY_MATCH_FAILED = 'POLICY_MATCH_FAILED';
	// Fallo al resolver la cuota candidata del pago.
	public static final String EVENT_INSTALLMENT_CANDIDATE_FAILED = 'INSTALLMENT_CANDIDATE_FAILED';
	// Fallo al aplicar las reglas de conciliacion sobre el pago.
	public static final String EVENT_RULES_EVALUATION_FAILED = 'RULES_EVALUATION_FAILED';
	// Fallo al calcular el score de confianza del pago.
	public static final String EVENT_SCORE_FAILED = 'SCORE_FAILED';
	// Fallo al crear o actualizar la conciliacion de un pago.
	public static final String EVENT_RECONCILIATION_BUILD_FAILED = 'RECONCILIATION_BUILD_FAILED';
	// Fallo al construir el recibo limpio de una conciliacion.
	public static final String EVENT_RECEIPT_BUILD_FAILED = 'RECEIPT_BUILD_FAILED';
	// Fallo al iniciar el eslabon siguiente. Es el de mayor impacto: el recibo queda creado
	// pero la cuota nunca se actualiza y el plan nunca se completa, sin error visible.
	public static final String EVENT_CHAIN_ENQUEUE_FAILED = 'CHAIN_ENQUEUE_FAILED';
	// Fallo al aplicar un recibo sobre su cuota.
	public static final String EVENT_INSTALLMENT_MATCH_FAILED = 'INSTALLMENT_MATCH_FAILED';
	// Fallo tecnico al actualizar la oportunidad comercial.
	public static final String EVENT_OPPORTUNITY_UPDATE_FAILED = 'OPPORTUNITY_UPDATE_FAILED';
	// Fallo al sellar la etapa alcanzada en el pago. Degrada la visibilidad del pipeline,
	// no el resultado del pago.
	public static final String EVENT_STAGE_STAMP_FAILED = 'STAGE_STAMP_FAILED';
	// Fallo al devolver la conciliacion a la bandeja tras reversar el recibo. Es grave: el
	// caso queda perdido, ni conciliado de verdad ni visible para el analista.
	public static final String EVENT_REVERSAL_RECONCILIATION_FAILED = 'REVERSAL_RECONCILIATION_FAILED';
	// Fallo al devolver el pago inbound al circuito de revision tras la reversa.
	public static final String EVENT_REVERSAL_INBOUND_FAILED = 'REVERSAL_INBOUND_FAILED';
	// Fallo al reabrir la cuota tras reversar su recibo. Es el mas grave de la cascada: la
	// cuota queda figurando como pagada sobre un cobro que ya no existe.
	public static final String EVENT_REVERSAL_INSTALLMENT_FAILED = 'REVERSAL_INSTALLMENT_FAILED';
	// La cuota se reabrio localizandola por el recibo o la conciliacion, porque no tenia
	// registrado el recibo que la concilio. Es un dato incoherente que conviene revisar.
	public static final String EVENT_REVERSAL_INSTALLMENT_UNLINKED = 'REVERSAL_INSTALLMENT_UNLINKED';
	// La poliza quedo sin cobros validos pero no tiene oportunidad de origen que señalar.
	public static final String EVENT_REVERSAL_OPPORTUNITY_MISSING = 'REVERSAL_OPPORTUNITY_MISSING';
	// Fallo al señalar o al retirar la señal en la oportunidad comercial.
	public static final String EVENT_REVERSAL_OPPORTUNITY_FAILED = 'REVERSAL_OPPORTUNITY_FAILED';

	// --- Codigos de evento: decisiones no evidentes en los datos ---
	// La poliza del recibo no tiene oportunidad de origen.
	public static final String EVENT_OPPORTUNITY_MISSING = 'OPPORTUNITY_NOT_CLOSED_MISSING';
	// La oportunidad esta en Closed Lost y no se reabre por un cobro.
	public static final String EVENT_OPPORTUNITY_LOST = 'OPPORTUNITY_NOT_CLOSED_LOST';
	// La integracion reenvio un pago ya conciliado con datos distintos a los conciliados.
	public static final String EVENT_INBOUND_RESENT_CHANGED = 'INBOUND_RESENT_WITH_CHANGES';
	// Un pago Sin Match se reenvio cuando su poliza ya existia: vuelve al circuito solo.
	public static final String EVENT_NO_MATCH_RETRIED = 'NO_MATCH_RETRIED';
	// Un pago detenido por llegar pagado sin fecha recibio la fecha en un reenvio y vuelve al circuito.
	public static final String EVENT_PAYMENT_DATE_COMPLETED = 'PAYMENT_DATE_COMPLETED';
	// La aseguradora envio un numero de cuota no numerico: el matcher pierde su senal de
	// mayor peso (+6 puntos por secuencia exacta) y el pago tiene mas chance de caer a
	// revision manual. Es calidad de dato de origen, no un fallo del motor.
	public static final String EVENT_INSTALLMENT_NUMBER_NOT_NUMERIC = 'INSTALLMENT_NUMBER_NOT_NUMERIC';
	// Estatus del recibo en la aseguradora. El motor deja de deducir si un mensaje
	// es un cobro por la sola presencia de una fecha y pasa a obedecer lo que reporta la
	// aseguradora; estos eventos hacen visible cada caso en que esa lectura no es directa.
	public static final String EVENT_CARRIER_STATUS_UNKNOWN = 'CARRIER_STATUS_UNKNOWN';
	public static final String EVENT_CARRIER_STATUS_MISSING = 'CARRIER_STATUS_MISSING';
	public static final String EVENT_CARRIER_STATUS_NOT_PAID = 'CARRIER_STATUS_NOT_PAID';
	public static final String EVENT_PAID_WITHOUT_PAYMENT_DATE = 'PAID_WITHOUT_PAYMENT_DATE';
	// Identificacion de la poliza por vigencia. Cuando un numero corresponde a
	// varias vigencias, cual se eligio y con que fecha no queda registrado en ningun campo.
	public static final String EVENT_POLICY_TERM_RESOLVED = 'POLICY_TERM_RESOLVED';
	public static final String EVENT_POLICY_TERM_AMBIGUOUS = 'POLICY_TERM_AMBIGUOUS';
	public static final String EVENT_MULTIPLE_OPEN_PLANS = 'MULTIPLE_OPEN_PLANS';
	// Reenvio con cambios.
	public static final String EVENT_RESEND_REVERSAL_FAILED = 'RESEND_REVERSAL_FAILED';
	public static final String EVENT_RESEND_NOT_REQUEUED = 'RESEND_NOT_REQUEUED';
	// Un pago del envio no pudo guardarse. El resto del envio sigue su curso; este queda
	// fuera y hay que volver a enviarlo una vez corregida la causa.
	public static final String EVENT_INBOUND_WRITE_FAILED = 'INBOUND_WRITE_FAILED';
	// Llego un reenvio invalido de un pago que ya teniamos bien: no se aplica, para no
	// pisar un pago valido con datos que no se pueden procesar.
	public static final String EVENT_INVALID_RESEND_IGNORED = 'INVALID_RESEND_IGNORED';
	// Fallo no previsto al procesar un envio completo: se deshizo todo lo que habia escrito.
	public static final String EVENT_ENDPOINT_FAILED = 'ENDPOINT_FAILED';
	// Cobro programado.
	public static final String EVENT_DUPLICATE_SCHEDULED_CHARGE = 'DUPLICATE_SCHEDULED_CHARGE';
	// Reapertura de una cuota cancelada.
	public static final String EVENT_INSTALLMENT_REOPENED = 'INSTALLMENT_REOPENED_FROM_CANCELLED';
	// No se pudo guardar el nuevo estado de una poliza; las demas del lote si se guardaron.
	public static final String EVENT_POLICY_STATUS_UPDATE_FAILED = 'POLICY_STATUS_UPDATE_FAILED';
	public static final String EVENT_INSTALLMENT_OVERDUE_FAILED = 'INSTALLMENT_OVERDUE_FAILED';
	public static final String EVENT_POLICY_SUMMARY_FAILED = 'POLICY_SUMMARY_FAILED';
	// Comunicacion de estado de poliza cuya poliza no se identifico: queda para revision manual.
	public static final String EVENT_POLICY_STATUS_NOTICE_TO_REVIEW = 'POLICY_STATUS_NOTICE_TO_REVIEW';
	// Estado de poliza comunicado por la aseguradora que no tiene equivalencia configurada.
	public static final String EVENT_CARRIER_POLICY_STATUS_UNMAPPED = 'CARRIER_POLICY_STATUS_UNMAPPED';
	// No se pudo guardar el estado comunicado en la poliza o el resultado en la comunicacion.
	public static final String EVENT_CARRIER_POLICY_STATUS_FAILED = 'CARRIER_POLICY_STATUS_FAILED';
	// Llego un cobro de una poliza que la aseguradora da por cancelada: lo revisa una persona.
	public static final String EVENT_PAYMENT_ON_CANCELLED_POLICY = 'PAYMENT_ON_CANCELLED_POLICY';
	// Llego un cobro en una moneda distinta a la de su poliza: no se concilia solo, lo revisa una persona.
	public static final String EVENT_PAYMENT_CURRENCY_MISMATCH = 'PAYMENT_CURRENCY_MISMATCH';
	// Llego un cobro de una aseguradora cuyos datos se cargan desde Handle: se guarda sin aplicarlo.
	public static final String EVENT_PAYMENT_HELD_BY_DATA_SOURCE = 'PAYMENT_HELD_BY_DATA_SOURCE';
	// Llego una comunicacion de poliza de una aseguradora cuyos datos se cargan desde Handle.
	public static final String EVENT_POLICY_UPDATE_HELD_BY_DATA_SOURCE = 'POLICY_UPDATE_HELD_BY_DATA_SOURCE';

	/**
	 * @creation date: 29/07/2026
	 * @author: Javier Torres - Volestra
	 * @description: Registra un error del modulo de cobranza. Atajo sobre AppLogger que fija
	 *               el dominio, para que los puntos de llamada del pipeline no lo repitan.
	 * @param stage: Etapa funcional (constantes STAGE_*).
	 * @param eventCode: Codigo del evento (constantes EVENT_*).
	 * @param e: Excepcion capturada.
	 * @return Entry para encadenar el registro afectado.
	 */
	public static AppLogger.Entry error(
		String stage,
		String eventCode,
		Exception e
	) {
		return AppLogger.error(AppLogger.DOMAIN_COBRANZA, stage, eventCode, e);
	}

	/**
	 * @creation date: 29/07/2026
	 * @author: Javier Torres - Volestra
	 * @description: Registra un error del modulo que no proviene de una excepcion, como el
	 *               que devuelve una operacion tolerante a fallos parciales.
	 * @param stage: Etapa funcional.
	 * @param eventCode: Codigo del evento.
	 * @param message: Mensaje legible con el error devuelto.
	 * @return Entry para encadenar el registro afectado.
	 */
	public static AppLogger.Entry error(
		String stage,
		String eventCode,
		String message
	) {
		return AppLogger.error(
			AppLogger.DOMAIN_COBRANZA,
			stage,
			eventCode,
			message
		);
	}

	/**
	 * @creation date: 29/07/2026
	 * @author: Javier Torres - Volestra
	 * @description: Registra una advertencia del modulo de cobranza.
	 * @param stage: Etapa funcional.
	 * @param eventCode: Codigo del evento.
	 * @param message: Mensaje legible con el motivo.
	 * @return Entry para encadenar el registro afectado.
	 */
	public static AppLogger.Entry warn(
		String stage,
		String eventCode,
		String message
	) {
		return AppLogger.warn(AppLogger.DOMAIN_COBRANZA, stage, eventCode, message);
	}

	/**
	 * @creation date: 29/07/2026
	 * @author: Javier Torres - Volestra
	 * @description: Registra un evento informativo del modulo de cobranza.
	 * @param stage: Etapa funcional.
	 * @param eventCode: Codigo del evento.
	 * @param message: Mensaje legible.
	 * @return Entry para encadenar el registro afectado.
	 */
	public static AppLogger.Entry info(
		String stage,
		String eventCode,
		String message
	) {
		return AppLogger.info(AppLogger.DOMAIN_COBRANZA, stage, eventCode, message);
	}

	/**
	 * @creation date: 29/07/2026
	 * @author: Javier Torres - Volestra
	 * @description: Registra que el eslabon siguiente del pipeline no llego a iniciarse.
	 *               Es el fallo mas dificil de detectar sin traza: el eslabon actual termina
	 *               correctamente y los pagos quedan detenidos sin ninguna senal de error.
	 *               Vive aca y no en cada eslabon porque los siete puntos de encadenamiento
	 *               registran exactamente lo mismo.
	 * @param stage: Etapa donde quedaron detenidos los pagos.
	 * @param e: Excepcion devuelta al intentar encolar.
	 * @param nextStep: Nombre del eslabon que no se ejecuto.
	 * @param pendingIds: Registros que quedaron sin continuar.
	 * @return
	 */
	public static void chainBreak(
		String stage,
		Exception e,
		String nextStep,
		Set<Id> pendingIds
	) {
		List<Id> ids = pendingIds == null
			? new List<Id>()
			: new List<Id>(pendingIds);
		AppLogger.Entry entry = error(stage, EVENT_CHAIN_ENQUEUE_FAILED, e)
			.appendDetails(
				'No llegó a iniciarse: ' +
					nextStep +
					'. Registros sin continuar (' +
					ids.size() +
					'): ' +
					String.join(ids, ', ')
			);
		if (!ids.isEmpty()) {
			entry.onRecord(ids[0]);
		}
	}

	/**
	 * @creation date: 29/07/2026
	 * @author: Javier Torres - Volestra
	 * @description: Sella la etapa alcanzada en los pagos indicados. Los cinco primeros
	 *               eslabones ya actualizan el pago y escriben la etapa en ese mismo DML;
	 *               del sexto en adelante el pipeline trabaja sobre conciliacion, recibo y
	 *               cuota, por lo que la etapa necesita su propia actualizacion. Es un unico
	 *               DML por eslabon, independiente de la cantidad de pagos.
	 *               Vive junto al catalogo de etapas para que agregar un eslabon signifique
	 *               tocar un solo archivo.
	 *               Si el sellado falla, se registra y se sigue: perder la etapa degrada la
	 *               visibilidad, no el resultado del pago.
	 * @param inboundPaymentIds: Pagos que completaron la etapa.
	 * @param stage: Etapa alcanzada (constantes STAGE_*).
	 * @return
	 */
	public static void markStage(Set<Id> inboundPaymentIds, String stage) {
		if (inboundPaymentIds == null || inboundPaymentIds.isEmpty()) {
			return;
		}
		List<InboundInsurancePayment__c> toStamp = new List<InboundInsurancePayment__c>();
		for (Id inboundId : inboundPaymentIds) {
			toStamp.add(
				new InboundInsurancePayment__c(Id = inboundId, pipelineStage__c = stage)
			);
		}
		try {
			update toStamp;
		} catch (Exception e) {
			error(stage, EVENT_STAGE_STAMP_FAILED, e);
		}
	}

	/**
	 * @creation date: 29/07/2026
	 * @author: Javier Torres - Volestra
	 * @description: Construye el finalizador del modulo para un eslabon del pipeline.
	 * @param stage: Etapa funcional del eslabon.
	 * @param recordIds: Registros que el eslabon esta procesando.
	 * @return Finalizador listo para adjuntar con System.attachFinalizer.
	 */
	public static AppLogFinalizer finalizerFor(String stage, Set<Id> recordIds) {
		return new AppLogFinalizer(AppLogger.DOMAIN_COBRANZA, stage, recordIds);
	}
}
