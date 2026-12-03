import { LightningElement, api, wire } from "lwc";
import { NavigationMixin } from "lightning/navigation";
import getTermsByPolicy from "@salesforce/apex/PolicyTermsController.getTermsByPolicy";
import { buildRows } from "./termRows";

const COLUMNS = [
	{
		label: "Vigencia",
		fieldName: "policyUrl",
		type: "url",
		initialWidth: 200,
		typeAttributes: { label: { fieldName: "periodLabel" }, target: "_self" },
		cellAttributes: { class: { fieldName: "currentClass" } }
	},
	{
		label: "Número de póliza",
		fieldName: "numberLabel",
		type: "text",
		initialWidth: 260,
		cellAttributes: { class: { fieldName: "currentClass" } }
	},
	{
		label: "Renovación",
		fieldName: "renewalLabel",
		type: "text",
		initialWidth: 230,
		cellAttributes: { class: { fieldName: "renewalClass" } }
	},
	{
		label: "Estado",
		fieldName: "status",
		type: "text",
		initialWidth: 110
	},
	{
		label: "Prima",
		fieldName: "premium",
		type: "currency",
		// Cada vigencia en su moneda; la UDI no tiene símbolo y sale «UDI 3,915.50».
		typeAttributes: { currencyCode: { fieldName: "currencyCode" } },
		cellAttributes: { alignment: "right" }
	},
	{
		label: "Pagado",
		fieldName: "paid",
		type: "currency",
		// Cada vigencia en su moneda; la UDI no tiene símbolo y sale «UDI 3,915.50».
		typeAttributes: { currencyCode: { fieldName: "currencyCode" } },
		cellAttributes: { alignment: "right" }
	},
	{
		label: "Pendiente",
		fieldName: "outstanding",
		type: "currency",
		// Cada vigencia en su moneda; la UDI no tiene símbolo y sale «UDI 3,915.50».
		typeAttributes: { currencyCode: { fieldName: "currencyCode" } },
		cellAttributes: { alignment: "right" }
	},
	{
		label: "Documentos",
		type: "button",
		initialWidth: 150,
		typeAttributes: {
			label: { fieldName: "documentsLabel" },
			name: "documents",
			variant: "base",
			disabled: { fieldName: "hasNoDocuments" }
		}
	}
];

// Solo aparece si alguna vigencia es de largo plazo.
const PREMIUM_PAYMENT_END_COLUMN = {
	label: "Paga primas hasta",
	fieldName: "premiumPaymentEndDate",
	type: "date-local",
	initialWidth: 140
};

export default class PolicyTerms extends NavigationMixin(LightningElement) {
	@api recordId;

	rows = [];
	error;

	@wire(getTermsByPolicy, { policyId: "$recordId" })
	wiredTerms({ data, error }) {
		if (data) {
			this.rows = buildRows(data);
			this.error = undefined;
		} else if (error) {
			this.error =
				(error.body && error.body.message) ||
				"No se pudieron cargar las vigencias.";
			this.rows = [];
		}
	}

	get hasRows() {
		return this.rows.length > 0;
	}

	get isLongTerm() {
		return this.rows.some((row) => !!row.premiumPaymentEndDate);
	}

	get columns() {
		if (!this.isLongTerm) {
			return COLUMNS;
		}
		const columns = [...COLUMNS];
		columns.splice(4, 0, PREMIUM_PAYMENT_END_COLUMN);
		return columns;
	}

	get isOnlyTerm() {
		return this.rows.length === 1;
	}

	get cardTitle() {
		return this.hasRows ? `Vigencias (${this.rows.length})` : "Vigencias";
	}

	/**
	 * Los documentos de cada vigencia cuelgan de su propia póliza. Se abren en el visor de archivos
	 * y no en la lista relacionada, que solo existe si «Archivos» está en el formato del perfil.
	 */
	handleRowAction(event) {
		if (event.detail.action.name !== "documents") {
			return;
		}
		const documentIds = event.detail.row.documentIds || [];
		if (!documentIds.length) {
			return;
		}
		this[NavigationMixin.Navigate]({
			type: "standard__namedPage",
			attributes: { pageName: "filePreview" },
			state: {
				recordIds: documentIds.join(","),
				selectedRecordId: documentIds[0]
			}
		});
	}
}
