class_name CareTeamServices
extends RefCounted
## The two collaborators the caregiver screens need, created lazily and shared:
## the repository (real backend by default) and the invite delivery (console by default).
## Screens ask here instead of constructing implementations, so tests and offline
## development can swap in fakes with override() and put things back with reset().

static var _repository: CareTeamRepository
static var _delivery: InviteDelivery


static func repository() -> CareTeamRepository:
	if _repository == null:
		_repository = SupabaseCareTeamRepository.new()
	return _repository


static func invite_delivery() -> InviteDelivery:
	if _delivery == null:
		_delivery = ConsoleInviteDelivery.new()
	return _delivery


static func override(new_repository: CareTeamRepository, new_delivery: InviteDelivery = null) -> void:
	_repository = new_repository
	_delivery = new_delivery


static func reset() -> void:
	_repository = null
	_delivery = null
