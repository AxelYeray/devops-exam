## Qué cambia
<!-- Descripción corta -->

## Servicio afectado
- [ ] app-ecs
- [ ] app-lambda
- [ ] infra (Terraform)

## Tipo de PR
- [ ] feature/* → desarrollo
- [ ] desarrollo → qa (liberación a QA)
- [ ] qa → prod (liberación a producción)
- [ ] hotfix/* → prod (con back-merge a qa y desarrollo)

## Checklist
- [ ] `node test.js` pasa en el servicio modificado
- [ ] Si hay cambios en infra: `terraform plan` revisado para el ambiente destino
- [ ] Probado en el ambiente anterior (curl / smoke test)
- [ ] Plan de rollback claro
