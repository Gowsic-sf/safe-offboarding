import { LightningElement, api } from 'lwc';

// lightning/platformShowToastEvent exposes no duration control - its
// default ("dismissible") mode auto-hides after roughly 3 seconds with no
// way to lengthen that, and "sticky" mode never auto-dismisses at all. A
// user explicitly asked for "at least 5 seconds, with a way to close it
// early" - neither platform mode can do both, so this component owns its
// own timer instead.
const AUTO_DISMISS_MS = 6000;

const ICON_BY_VARIANT = {
    success: 'utility:success',
    error: 'utility:error',
    warning: 'utility:warning',
    info: 'utility:info'
};

let nextToastId = 0;

export default class OffboardingToastContainer extends LightningElement {
    toasts = [];

    // Public entry point for a component that has direct access to this
    // element (a parent holding a template ref). Components that don't -
    // anything nested more than one level deep - dispatch a bubbling
    // "offboardingtoast" CustomEvent instead; see class header.
    @api
    addToast({ title, message, variant }) {
        const id = `toast-${(nextToastId += 1)}`;
        const normalizedVariant = ICON_BY_VARIANT[variant] ? variant : 'info';
        const timeoutId = setTimeout(() => {
            this.removeToast(id);
        }, AUTO_DISMISS_MS);

        this.toasts = [
            ...this.toasts,
            {
                id,
                title,
                message,
                timeoutId,
                iconName: ICON_BY_VARIANT[normalizedVariant],
                toastCssClass: `toast toast-${normalizedVariant}`
            }
        ];
    }

    removeToast(id) {
        const toast = this.toasts.find((entry) => entry.id === id);
        if (toast) {
            clearTimeout(toast.timeoutId);
        }
        this.toasts = this.toasts.filter((entry) => entry.id !== id);
    }

    handleClose(event) {
        this.removeToast(event.currentTarget.dataset.toastId);
    }

    disconnectedCallback() {
        this.toasts.forEach((toast) => clearTimeout(toast.timeoutId));
    }
}
