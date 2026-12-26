extends SceneTree
## Child process of quit_deadlock_test.gd: quits while a worker task of the game still has meshes to read back.
## Mesh.surface_get_arrays() on a worker waits until the main thread works off the renderer's queue, and at the end of
## the program the engine (4.6) waits for the workers without doing so. LateMaterials.start() has to end the task first.
## Nothing here holds the job, as nothing holds it in the game once the scene tree is gone. With "-- bare" the task goes
## to the pool directly, its job held by a static: the case that hangs.

## Long enough that the quit comes first (ms).
const WORK_MS := 700
const READS := 5

static var _held: Job


class Job extends RefCounted:
	var mesh := ArrayMesh.new()
	var note := "alive"

	func run() -> void:
		for i in READS:
			OS.delay_msec(int(float(WORK_MS) / READS))
			mesh.surface_get_arrays(0)
		print("QUIT_PROBE job ended ", note)


func _initialize() -> void:
	var job := Job.new()
	job.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	if OS.get_cmdline_user_args().has("bare"):
		WorkerThreadPool.add_task(job.run, false, "quit probe, bare")
		_held = job
	else:
		LateMaterials.start(job.run, "quit probe")
	quit()
