import { Want } from '@kit.AbilityKit'
import { fileIo } from '@kit.CoreFileKit'
import { formBindingData, FormExtensionAbility, formProvider } from '@kit.FormKit'
import { MusicWidgetService } from '../services/MusicWidgetService'
import { commonEventManager } from '@kit.BasicServicesKit'
import { MusicCardProtocol } from '../services/MusicCardProtocol'

export default class MusicCardAbility extends FormExtensionAbility {
  private imageFile?: fileIo.File
  private static readonly FORM_IDS_FILE: string = 'music_card_ids.json'
  private saveFormId(formId: string, dimension?: number, name?: string): void {
    if (!formId) {
      return
    }
    const path = `${this.context.filesDir}/${MusicCardAbility.FORM_IDS_FILE}`
    let ids: string[] = []
    try {
      if (fileIo.accessSync(path)) {
        ids = JSON.parse(fileIo.readTextSync(path)) as string[]
      }
    } catch (_error) {
      ids = []
    }
    if (!ids.includes(formId)) {
      ids.push(formId)
      const file = fileIo.openSync(path,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC)
      try {
        fileIo.writeSync(file.fd, JSON.stringify(ids))
      } finally {
        fileIo.closeSync(file)
      }
    }
    if (dimension !== undefined && dimension > 0) {
      const dimensions = MusicWidgetService.dimensions(this.context)
      dimensions[formId] = dimension
      const file = fileIo.openSync(`${this.context.filesDir}/${MusicWidgetService.DIMENSIONS_FILE}`,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
      try { fileIo.writeSync(file.fd, JSON.stringify(dimensions)) } finally { fileIo.closeSync(file.fd) }
    }
    if (name) {
      const names = MusicWidgetService.names(this.context)
      names[formId] = MusicWidgetService.validName(name)
      const file = fileIo.openSync(`${this.context.filesDir}/${MusicWidgetService.NAMES_FILE}`,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
      try { fileIo.writeSync(file.fd, JSON.stringify(names)) } finally { fileIo.closeSync(file.fd) }
    }
  }

  private formIdFromWant(want: Want): string {
    const value = want.parameters?.['ohos.extra.param.key.form_identity']
    return value === undefined || value === null ? '' : value.toString()
  }

  private bindingData(dimension: number = 2, name: string = 'music_card'): formBindingData.FormBindingData {
    if (this.imageFile) { fileIo.closeSync(this.imageFile.fd); this.imageFile = undefined }
    const lease = MusicWidgetService.binding(MusicWidgetService.read(this.context), dimension, name, this.context)
    this.imageFile = lease.file
    return lease.data
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    const dimension = Number(want.parameters?.['ohos.extra.param.key.form_dimension']) || 2
    const name = MusicWidgetService.validName(String(want.parameters?.['ohos.extra.param.key.form_name'] || 'music_card'))
    const id = this.formIdFromWant(want)
    this.saveFormId(id, dimension, name)
    MusicWidgetService.refresh(this.context, name).then(() => this.updateBinding(id)).catch(() => {})
    return this.bindingData(dimension, name)
  }

  onUpdateForm(formId: string): void {
    this.saveFormId(formId)
    const name = MusicWidgetService.names(this.context)[formId] || 'music_card'
    MusicWidgetService.refresh(this.context, name).catch(() => {}).then(() => this.updateBinding(formId))
  }

  private updateBinding(formId: string): void {
    if (!formId) { return }
    const names = MusicWidgetService.names(this.context)
    const lease = MusicWidgetService.binding(MusicWidgetService.read(this.context),
      MusicWidgetService.dimensions(this.context)[formId] || 2, names[formId] || 'music_card', this.context)
    formProvider.updateForm(formId, lease.data).catch(() => {}).finally(() => {
      if (lease.file) { fileIo.closeSync(lease.file.fd) }
    })
  }

  onRemoveForm(formId: string): void {
    const path = `${this.context.filesDir}/${MusicCardAbility.FORM_IDS_FILE}`
    try {
      const ids = (JSON.parse(fileIo.readTextSync(path)) as string[]).filter((id: string) => id !== formId)
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
      try { fileIo.writeSync(file.fd, JSON.stringify(ids)) } finally { fileIo.closeSync(file.fd) }
    } catch (_error) {}
    try {
      const oldDimensions = MusicWidgetService.dimensions(this.context)
      const oldNames = MusicWidgetService.names(this.context)
      const dimensions: Record<string, number> = {}
      const names: Record<string, string> = {}
      for (const id of Object.keys(oldDimensions)) { if (id !== formId) { dimensions[id] = oldDimensions[id] } }
      for (const id of Object.keys(oldNames)) { if (id !== formId) { names[id] = oldNames[id] } }
      const dimensionFile = fileIo.openSync(`${this.context.filesDir}/${MusicWidgetService.DIMENSIONS_FILE}`,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
      try { fileIo.writeSync(dimensionFile.fd, JSON.stringify(dimensions)) } finally { fileIo.closeSync(dimensionFile.fd) }
      const nameFile = fileIo.openSync(`${this.context.filesDir}/${MusicWidgetService.NAMES_FILE}`,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
      try { fileIo.writeSync(nameFile.fd, JSON.stringify(names)) } finally { fileIo.closeSync(nameFile.fd) }
    } catch (_error) {}
  }

  onDestroy(): void {
    if (this.imageFile) { fileIo.closeSync(this.imageFile.fd); this.imageFile = undefined }
  }

  onFormEvent(formId: string, message: string): void {
    if (message === 'refresh') {
      this.onUpdateForm(formId)
      return
    }
    const command = MusicCardProtocol.parse(message)
    if (!command) { return }
    commonEventManager.publish(MusicCardProtocol.EVENT, { data: JSON.stringify(command) }, (error) => {
      if (error) { console.error(`[MusicCard] message delivery failed: ${error.code}`) }
    })
  }
}
