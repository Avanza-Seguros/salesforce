import { LightningElement, api, track, wire } from 'lwc';
import {NavigationMixin} from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getFiles from '@salesforce/apex/GetFilesSelected.getFiles';
import getNormalFiles from '@salesforce/apex/GetFilesSelected.getNormalFiles';
import UpdateFile from '@salesforce/apex/GetFilesSelected.UpdateFile';


export default class SelectedFiles extends NavigationMixin(LightningElement) {

    @api recordId;
    @track filesList = [];
    @track filesListNormal = [];
    
    @wire(getFiles, {IdRecord: "$recordId"})
    getDataSelectedFiles({data, error}){ 
        if(data){
            console.log('selected '+data);
            this.filesList = Object.keys(data).map(item=>({
                "label": data[item].Title,
                "value": item,
                "Id": data[item].Id,
                "ContentDocumentId": data[item].ContentDocumentId,
                "Extension": data[item].FileExtension,
                "Date": data[item].ContentModifiedDate,
                "ModifiedBy": data[item].ContentModifiedBy.Name

            }));
        }
    }

    @wire(getNormalFiles, {IdRecord: "$recordId"})
    getDataNormalFiles({data, error}){ 
        if(data){
            console.log('normal '+data);
            this.filesListNormal = Object.keys(data).map(item=>({
                "label": data[item].Title,
                "value": item,
                "Id": data[item].Id,
                "ContentDocumentId": data[item].ContentDocumentId,
                "Extension": data[item].FileExtension,
                "Date": data[item].ContentModifiedDate,
                "ModifiedBy": data[item].ContentModifiedBy.Name

            }));
        }
    }

    // Cartas de autorización: marca TODOS los archivos que se subieron y, cuando terminan, recarga una sola vez
    // (antes recargaba al terminar el primero y, con varios, algunos se quedaban sin marcar).
    async reloadPage(event){
        const uploadedFiles = (event.detail && event.detail.files) || [];
        const resultados = await Promise.allSettled(uploadedFiles.map((f) => UpdateFile({ IdRecord: f.documentId })));
        const fallidos = uploadedFiles.filter((f, i) => resultados[i].status === 'rejected').map((f) => f.name);
        if (fallidos.length) {
            // Sin recargar, para que se lea el aviso.
            this.dispatchEvent(new ShowToastEvent({ title: 'Cartas de autorización', variant: 'warning', mode: 'sticky',
                message: `No se marcaron como carta: ${fallidos.join(', ')}. Vuelve a subirlas.` }));
            return;
        }
        window.location.reload();
    }

    reloadPageNormalFiles(event){
        window.location.reload();
    }

    viewRecord(event){
        this[NavigationMixin.Navigate]({
            type: 'standard__namedPage',
            attributes: {
                pageName: 'filePreview'
            },
            state:{
                selectedRecordId: event.target.dataset.id
            }
        });
    }

}