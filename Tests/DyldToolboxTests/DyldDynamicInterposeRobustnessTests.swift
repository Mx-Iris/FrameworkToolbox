#if canImport(Darwin) && _pointerBitWidth(_64) && os(macOS)

import Darwin
import Dispatch
import Testing

@testable import DyldToolbox

/// Failure modes outside the single-threaded apply / revert cycle that
/// `DyldDynamicInterposeTests` covers. Each runs as an exit test: the failures
/// are a bad memory access, which would take the test runner down with it.
@Suite("DyldDynamicInterpose robustness")
struct DyldDynamicInterposeRobustnessTests {

    /// A record outliving its image — a plug-in `dlclose`d after `applyAll()`
    /// — points at memory that is no longer mapped. Reverting must leave it
    /// alone instead of reading it.
    @Test("reverting after the image has been unloaded does not touch its memory")
    func revertingAfterImageUnloadSkipsIt() async {
        await #expect(processExitsWith: .success) {
            let pageSize = Int(sysconf(_SC_PAGESIZE))
            guard let page = mmap(nil, pageSize, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
                  page != MAP_FAILED
            else {
                exit(6)
            }
            let slot = page.assumingMemoryBound(to: UInt.self)
            slot.pointee = 0x2222
            rewrittenSlotRecordsByApplicationOrder.withLock { records in
                records.append(
                    RewrittenSlotRecord(
                        imagePath: "/Unloaded/Plugin.bundle/Contents/MacOS/Plugin",
                        segmentName: "__DATA_CONST",
                        sectionName: "__got",
                        slot: slot,
                        originalValue: 0x1111,
                        interposedValue: 0x2222,
                        protectionToRestore: PROT_READ
                    )
                )
            }
            munmap(page, pageSize)

            DyldDynamicInterpose.revertAll()
            exit(rewrittenSlotRecordsByApplicationOrder.withLock { $0.isEmpty } ? 0 : 5)
        }
    }

    /// Applying and reverting each make a page writable, write, and put the
    /// protection back. Two of them interleaved on one page let the second
    /// restore read-only while the first is still writing.
    @Test("concurrent applying and reverting do not fault")
    func concurrentApplyAndRevertDoNotFault() async {
        await #expect(processExitsWith: .success) {
            let tuples = DyldDynamicInterpose.registeredTuples()
            guard !tuples.isEmpty else { exit(6) }
            DispatchQueue.concurrentPerform(iterations: 4) { threadIndex in
                for _ in 0..<5_000 {
                    if threadIndex.isMultiple(of: 2) {
                        DyldDynamicInterpose.apply(tuples, to: .image(#dsohandle))
                    } else {
                        DyldDynamicInterpose.revertAll()
                    }
                }
            }
            DyldDynamicInterpose.revertAll()
        }
    }

    /// The shared cache maps `__DATA_CONST` read-only through the cache itself,
    /// whatever the segment's flags say. Opening a symbol pointer page there
    /// for writing and closing it again must leave it as read-only as it was.
    /// Nothing is written: the page is only opened and closed, which is the
    /// part that decides the protection left behind.
    @Test("a shared cache image's symbol pointer page keeps its protection once written to")
    func sharedCacheSymbolPointerPageKeepsItsProtection() throws {
        let sharedCacheFlag: UInt32 = 0x8000_0000 // MH_DYLIB_IN_CACHE
        var candidate: (section: SymbolPointerSection, imagePath: String)?
        imageSearch: for image in MachOImageScanner.loadedImages()
        where image.machHeader.pointee.flags & sharedCacheFlag != 0 {
            for section in MachOImageScanner.symbolPointerSections(of: image)
            where section.segmentName == "__DATA_CONST" {
                candidate = (section, image.path)
                break imageSearch
            }
        }
        let (section, imagePath) = try #require(candidate, "no shared cache image with a __DATA_CONST symbol pointer section")
        let slotAddress = UInt(bitPattern: section.firstSlot)
        let protectionBefore = try #require(currentProtection(of: UnsafeRawPointer(section.firstSlot)))

        let failureErrorNumber = MachOImageScanner.withWritableMemory(
            startAddress: slotAddress,
            endAddress: slotAddress + UInt(MemoryLayout<UInt>.size),
            restoringProtection: section.protectionToRestore
        ) {}

        #expect(failureErrorNumber == nil)
        #expect(
            currentProtection(of: UnsafeRawPointer(section.firstSlot)) == protectionBefore,
            "\(imagePath) \(section.segmentName),\(section.sectionName): protection \(protectionBefore) before, \(currentProtection(of: UnsafeRawPointer(section.firstSlot)) ?? -1) after"
        )
    }
}

/// The current protection of the page holding `address`.
private func currentProtection(of address: UnsafeRawPointer) -> vm_prot_t? {
    var regionAddress = mach_vm_address_t(UInt(bitPattern: address))
    var regionSize: mach_vm_size_t = 0
    var regionInformation = vm_region_basic_info_data_64_t()
    var informationCount = mach_msg_type_number_t(
        MemoryLayout<vm_region_basic_info_data_64_t>.size / MemoryLayout<natural_t>.size
    )
    var objectName: mach_port_t = 0
    let result = withUnsafeMutablePointer(to: &regionInformation) { informationPointer in
        informationPointer.withMemoryRebound(to: Int32.self, capacity: Int(informationCount)) { reboundPointer in
            mach_vm_region(
                mach_task_self_,
                &regionAddress,
                &regionSize,
                VM_REGION_BASIC_INFO_64,
                reboundPointer,
                &informationCount,
                &objectName
            )
        }
    }
    guard result == KERN_SUCCESS else { return nil }
    return regionInformation.protection
}

#endif
