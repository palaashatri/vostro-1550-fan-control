/*
 * ecaccess.sys - minimal WDM driver that exposes the ACPI Embedded Controller
 * (I/O ports 0x62/0x66) to user mode for experimentation on a test machine.
 *
 * User-mode interface:
 *   \\.\EcAccess
 *   IOCTL_EC_READ  - input: 1 byte EC offset;            output: 1 byte value
 *   IOCTL_EC_WRITE - input: 2 bytes { offset, value }
 *
 * The driver implements the standard EC handshake (IBF/OBF) with timeouts.
 * It does NOT arbitrate with the ACPI EC driver other than that handshake.
 * Use at your own risk - writing wrong EC registers can hang or damage the EC.
 */

#include <ntddk.h>

#define DEVICE_NAME  L"\\Device\\EcAccess"
#define SYMLINK_NAME L"\\DosDevices\\EcAccess"

#define EC_DATA_PORT   ((PUCHAR)0x62)
#define EC_CMD_PORT    ((PUCHAR)0x66)
#define EC_STATUS_OBF  0x01
#define EC_STATUS_IBF  0x02
#define EC_CMD_READ    0x80
#define EC_CMD_WRITE   0x81

#define IOCTL_EC_READ  CTL_CODE(FILE_DEVICE_UNKNOWN, 0x800, METHOD_BUFFERED, FILE_ANY_ACCESS)
#define IOCTL_EC_WRITE CTL_CODE(FILE_DEVICE_UNKNOWN, 0x801, METHOD_BUFFERED, FILE_ANY_ACCESS)
#define IOCTL_SMM_CALL CTL_CODE(FILE_DEVICE_UNKNOWN, 0x802, METHOD_BUFFERED, FILE_ANY_ACCESS)
#define IOCTL_EC_MMIO_READ  CTL_CODE(FILE_DEVICE_UNKNOWN, 0x803, METHOD_BUFFERED, FILE_ANY_ACCESS)
#define IOCTL_EC_MMIO_WRITE CTL_CODE(FILE_DEVICE_UNKNOWN, 0x804, METHOD_BUFFERED, FILE_ANY_ACCESS)
#define IOCTL_EC_READ_BLOCK CTL_CODE(FILE_DEVICE_UNKNOWN, 0x805, METHOD_BUFFERED, FILE_ANY_ACCESS)

/* AMI EC MMIO window (value of OememSmiCore global at RVA 0x14370). */
#define EC_MMIO_BASE_ADDR 0xFE801001ULL
#define EC_MMIO_SIZE      0x200

static PUCHAR g_EcMmio = NULL;

typedef struct _EC_MMIO_REQUEST {
    USHORT Offset;
    USHORT Length;
    UCHAR  Data[1];
} EC_MMIO_REQUEST, *PEC_MMIO_REQUEST;

typedef struct _EC_WRITE_REQUEST {
    UCHAR Offset;
    UCHAR Value;
} EC_WRITE_REQUEST, *PEC_WRITE_REQUEST;

typedef struct _SMM_CALL_REQUEST {
    UINT32 Eax;
    UINT32 Ebx;
    UINT32 Ecx;
    UINT32 Edx;
} SMM_CALL_REQUEST, *PSMM_CALL_REQUEST;

/* Implemented in smmcall.asm: presets EAX/EBX/ECX/EDX, triggers SW SMI via
 * APMC port 0xB2 (AL), stores resulting EAX/EBX/ECX/EDX to OutRegs. */
VOID SmmTrigger(UINT32 Eax, UINT32 Ebx, UINT32 Ecx, UINT32 Edx, PUINT32 OutRegs);

/* Wait until (status & Mask) == Expected, or timeout (ms).
 * Spin-wait with short stalls: KeDelayExecutionThread(1ms) oversleeps to
 * ~15-40ms on this system, making each EC byte read cost ~42ms. */
static NTSTATUS EcWaitStatus(UCHAR Mask, UCHAR Expected, ULONG TimeoutMs)
{
    ULONG spins = TimeoutMs * 10; /* 100 us per spin */

    while (spins-- > 0) {
        if ((READ_PORT_UCHAR(EC_CMD_PORT) & Mask) == Expected) {
            return STATUS_SUCCESS;
        }
        KeStallExecutionProcessor(100);
    }
    return STATUS_IO_TIMEOUT;
}

static NTSTATUS EcRead(UCHAR Offset, PUCHAR Value)
{
    NTSTATUS status;

    status = EcWaitStatus(EC_STATUS_IBF, 0, 100);
    if (!NT_SUCCESS(status)) return status;

    WRITE_PORT_UCHAR(EC_CMD_PORT, EC_CMD_READ);

    status = EcWaitStatus(EC_STATUS_IBF, 0, 100);
    if (!NT_SUCCESS(status)) return status;

    WRITE_PORT_UCHAR(EC_DATA_PORT, Offset);

    status = EcWaitStatus(EC_STATUS_OBF, EC_STATUS_OBF, 100);
    if (!NT_SUCCESS(status)) return status;

    *Value = READ_PORT_UCHAR(EC_DATA_PORT);
    return STATUS_SUCCESS;
}

static NTSTATUS EcWrite(UCHAR Offset, UCHAR Value)
{
    NTSTATUS status;

    status = EcWaitStatus(EC_STATUS_IBF, 0, 100);
    if (!NT_SUCCESS(status)) return status;

    WRITE_PORT_UCHAR(EC_CMD_PORT, EC_CMD_WRITE);

    status = EcWaitStatus(EC_STATUS_IBF, 0, 100);
    if (!NT_SUCCESS(status)) return status;

    WRITE_PORT_UCHAR(EC_DATA_PORT, Offset);

    status = EcWaitStatus(EC_STATUS_IBF, 0, 100);
    if (!NT_SUCCESS(status)) return status;

    WRITE_PORT_UCHAR(EC_DATA_PORT, Value);
    return STATUS_SUCCESS;
}

static NTSTATUS EcCreateClose(PDEVICE_OBJECT DeviceObject, PIRP Irp)
{
    UNREFERENCED_PARAMETER(DeviceObject);

    Irp->IoStatus.Status = STATUS_SUCCESS;
    Irp->IoStatus.Information = 0;
    IoCompleteRequest(Irp, IO_NO_INCREMENT);
    return STATUS_SUCCESS;
}

static NTSTATUS EcDeviceControl(PDEVICE_OBJECT DeviceObject, PIRP Irp)
{
    PIO_STACK_LOCATION stack;
    PVOID buffer;
    ULONG inputLength;
    ULONG outputLength;
    NTSTATUS status = STATUS_INVALID_DEVICE_REQUEST;
    ULONG_PTR info = 0;

    UNREFERENCED_PARAMETER(DeviceObject);

    stack = IoGetCurrentIrpStackLocation(Irp);
    buffer = Irp->AssociatedIrp.SystemBuffer;
    inputLength = stack->Parameters.DeviceIoControl.InputBufferLength;
    outputLength = stack->Parameters.DeviceIoControl.OutputBufferLength;

    switch (stack->Parameters.DeviceIoControl.IoControlCode) {
    case IOCTL_EC_READ:
        if (buffer != NULL && inputLength >= sizeof(UCHAR) && outputLength >= sizeof(UCHAR)) {
            UCHAR value = 0;
            status = EcRead(*(PUCHAR)buffer, &value);
            if (NT_SUCCESS(status)) {
                *(PUCHAR)buffer = value;
                info = sizeof(UCHAR);
            }
        } else {
            status = STATUS_BUFFER_TOO_SMALL;
        }
        break;

    case IOCTL_EC_WRITE:
        if (buffer != NULL && inputLength >= sizeof(EC_WRITE_REQUEST)) {
            PEC_WRITE_REQUEST request = (PEC_WRITE_REQUEST)buffer;
            status = EcWrite(request->Offset, request->Value);
            if (NT_SUCCESS(status)) {
                info = sizeof(EC_WRITE_REQUEST);
            }
        } else {
            status = STATUS_BUFFER_TOO_SMALL;
        }
        break;

    case IOCTL_EC_READ_BLOCK:
        if (buffer != NULL && inputLength >= 4 && outputLength >= 1) {
            USHORT offset = *(PUSHORT)buffer;
            USHORT length = *(PUSHORT)((PUCHAR)buffer + 2);
            if (length > 0 && (ULONG)offset + length <= 256 && outputLength >= length) {
                ULONG i;
                NTSTATUS st = STATUS_SUCCESS;
                for (i = 0; i < length; i++) {
                    UCHAR v = 0;
                    st = EcRead((UCHAR)(offset + i), &v);
                    if (!NT_SUCCESS(st)) break;
                    ((PUCHAR)buffer)[i] = v;
                }
                status = st;
                info = NT_SUCCESS(st) ? length : 0;
            } else {
                status = STATUS_INVALID_PARAMETER;
            }
        } else {
            status = STATUS_BUFFER_TOO_SMALL;
        }
        break;

    case IOCTL_EC_MMIO_READ:
        if (buffer != NULL && g_EcMmio != NULL &&
            inputLength >= sizeof(USHORT) && outputLength >= 2) {
            USHORT offset = *(PUSHORT)buffer;
            ULONG toCopy = outputLength - 2 < (EC_MMIO_SIZE - offset) ? outputLength - 2 : (EC_MMIO_SIZE - offset);
            if (offset < EC_MMIO_SIZE && toCopy > 0) {
                RtlCopyMemory((PUCHAR)buffer + 2, g_EcMmio + offset, toCopy);
                status = STATUS_SUCCESS;
                info = 2 + toCopy;
            } else {
                status = STATUS_INVALID_PARAMETER;
            }
        } else {
            status = STATUS_BUFFER_TOO_SMALL;
        }
        break;

    case IOCTL_EC_MMIO_WRITE:
        if (buffer != NULL && g_EcMmio != NULL &&
            inputLength >= sizeof(EC_MMIO_REQUEST) && inputLength >= 4) {
            PEC_MMIO_REQUEST request = (PEC_MMIO_REQUEST)buffer;
            if (request->Offset + request->Length <= EC_MMIO_SIZE &&
                inputLength >= 4 + (ULONG)request->Length) {
                RtlCopyMemory(g_EcMmio + request->Offset, request->Data, request->Length);
                status = STATUS_SUCCESS;
                info = inputLength;
            } else {
                status = STATUS_INVALID_PARAMETER;
            }
        } else {
            status = STATUS_BUFFER_TOO_SMALL;
        }
        break;

    case IOCTL_SMM_CALL:
        if (buffer != NULL && inputLength >= sizeof(SMM_CALL_REQUEST) &&
            outputLength >= sizeof(SMM_CALL_REQUEST)) {
            PSMM_CALL_REQUEST request = (PSMM_CALL_REQUEST)buffer;
            SMM_CALL_REQUEST input = *request;
            UINT32 outRegs[4] = { 0, 0, 0, 0 };
            SmmTrigger(input.Eax, input.Ebx, input.Ecx, input.Edx, outRegs);
            request->Eax = outRegs[0];
            request->Ebx = outRegs[1];
            request->Ecx = outRegs[2];
            request->Edx = outRegs[3];
            status = STATUS_SUCCESS;
            info = sizeof(SMM_CALL_REQUEST);
        } else {
            status = STATUS_BUFFER_TOO_SMALL;
        }
        break;
    }

    Irp->IoStatus.Status = status;
    Irp->IoStatus.Information = info;
    IoCompleteRequest(Irp, IO_NO_INCREMENT);
    return status;
}

static VOID EcUnload(PDRIVER_OBJECT DriverObject)
{
    UNICODE_STRING symLinkName;
    RtlInitUnicodeString(&symLinkName, SYMLINK_NAME);
    IoDeleteSymbolicLink(&symLinkName);
    IoDeleteDevice(DriverObject->DeviceObject);
    if (g_EcMmio != NULL) {
        MmUnmapIoSpace(g_EcMmio, EC_MMIO_SIZE);
        g_EcMmio = NULL;
    }
}

NTSTATUS DriverEntry(PDRIVER_OBJECT DriverObject, PUNICODE_STRING RegistryPath)
{
    PDEVICE_OBJECT deviceObject = NULL;
    UNICODE_STRING deviceName;
    UNICODE_STRING symLinkName;
    NTSTATUS status;

    UNREFERENCED_PARAMETER(RegistryPath);

    RtlInitUnicodeString(&deviceName, DEVICE_NAME);
    RtlInitUnicodeString(&symLinkName, SYMLINK_NAME);

    status = IoCreateDevice(DriverObject, 0, &deviceName, FILE_DEVICE_UNKNOWN,
                            FILE_DEVICE_SECURE_OPEN, FALSE, &deviceObject);
    if (!NT_SUCCESS(status)) {
        return status;
    }

    status = IoCreateSymbolicLink(&symLinkName, &deviceName);
    if (!NT_SUCCESS(status)) {
        IoDeleteDevice(deviceObject);
        return status;
    }

    DriverObject->MajorFunction[IRP_MJ_CREATE] = EcCreateClose;
    DriverObject->MajorFunction[IRP_MJ_CLOSE] = EcCreateClose;
    DriverObject->MajorFunction[IRP_MJ_DEVICE_CONTROL] = EcDeviceControl;
    DriverObject->DriverUnload = EcUnload;

    {
        PHYSICAL_ADDRESS ecMmioPhys;
        ecMmioPhys.QuadPart = EC_MMIO_BASE_ADDR;
        g_EcMmio = (PUCHAR)MmMapIoSpace(ecMmioPhys, EC_MMIO_SIZE, MmNonCached);
    }
    /* Non-fatal if mapping fails: EC port IOCTLs still work. */

    return STATUS_SUCCESS;
}
