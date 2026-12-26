import CoreData
import Foundation

@main
struct CertificateDeleteRollbackTests {
	static func main() throws {
		let entity = NSEntityDescription()
		entity.name = "Certificate"
		entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
		let attribute = NSAttributeDescription()
		attribute.name = "uuid"
		attribute.attributeType = .stringAttributeType
		attribute.isOptional = false
		entity.properties = [attribute]
		let model = NSManagedObjectModel()
		model.entities = [entity]
		let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
		try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
		let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
		context.persistentStoreCoordinator = coordinator
		let certificate = NSManagedObject(entity: entity, insertInto: context)
		certificate.setValue("A", forKey: "uuid")
		let unrelated = NSManagedObject(entity: entity, insertInto: context)
		unrelated.setValue("B", forKey: "uuid")
		try context.save()
		unrelated.setValue(nil, forKey: "uuid") // Inject unrelated validation failure.
		certificate.setValue("renamed", forKey: "uuid")
		let changes = certificate.changedValues()
		context.delete(certificate)
		do {
			try context.save()
			fatalError("injected validation error must fail the save")
		} catch { }
		context.refresh(certificate, mergeChanges: false)
		for (key, value) in changes { certificate.setValue(value is NSNull ? nil : value, forKey: key) }
		precondition(!certificate.isDeleted, "failed deletion must be cancelled")
		precondition(certificate.value(forKey: "uuid") as? String == "renamed", "certificate edits must survive")
		precondition(unrelated.value(forKey: "uuid") == nil, "unrelated edits must not be rolled back")
		let fetched = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "Certificate"))
		precondition(fetched.count == 2 && fetched.contains(certificate), "certificate must be available after failed save")
		unrelated.setValue("B", forKey: "uuid")
		try context.save()
		print("PASS: failed certificate delete is cancelled without rolling back unrelated edits")
	}
}
