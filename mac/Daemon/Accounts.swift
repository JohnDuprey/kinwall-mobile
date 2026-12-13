import Foundation
import OpenDirectory

struct AccountDirectory {
    func list() throws -> [LocalAccount] {
        let node = try ODNode(session: ODSession.default(), type: UInt32(kODNodeTypeLocalNodes))
        let query = try ODQuery(node: node, forRecordTypes: kODRecordTypeUsers, attribute: kODAttributeTypeUniqueID,
            matchType: ODMatchType(kODMatchAny), queryValues: nil,
            returnAttributes: [kODAttributeTypeUniqueID, kODAttributeTypeRecordName, kODAttributeTypeFullName, kODAttributeTypeGUID], maximumResults: 0)
        return try (query.resultsAllowingPartial(false) as? [ODRecord] ?? []).compactMap { record -> LocalAccount? in
            func value(_ key: String) throws -> String? { try (record.values(forAttribute: key) as? [String])?.first }
            guard let uidText = try value(kODAttributeTypeUniqueID), let uid = UInt32(uidText), uid >= 501,
                  let name = try value(kODAttributeTypeRecordName), !name.hasPrefix("_"), name != "nobody",
                  let uuid = try value(kODAttributeTypeGUID) else { return nil }
            var userUUID = UUID().uuid, groupUUID = UUID().uuid
            var member: Int32 = 0
            guard let adminGroup = getgrnam("admin"),
                  mbr_uid_to_uuid(uid, &userUUID) == 0,
                  mbr_gid_to_uuid(adminGroup.pointee.gr_gid, &groupUUID) == 0,
                  mbr_check_membership(&userUUID, &groupUUID, &member) == 0 else {
                throw HelperError.message("Could not check account permissions. Try again.")
            }
            let admin = member != 0
            return try LocalAccount(uid: uid, name: name, realName: value(kODAttributeTypeFullName) ?? name,
                                    uuid: uuid, admin: admin)
        }.sorted { $0.uid < $1.uid }
    }
    func isAdmin(_ uid: UInt32) throws -> Bool {
        try uid == 0 || list().contains { $0.uid == uid && $0.admin }
    }
}
