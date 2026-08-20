import { createElement } from 'lwc';
import OffboardingToastContainer from 'c/offboardingToastContainer';

function createContainer() {
    const element = createElement('c-offboarding-toast-container', { is: OffboardingToastContainer });
    document.body.appendChild(element);
    return element;
}

describe('c-offboarding-toast-container', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.useRealTimers();
    });

    it('renders a toast with the given title, message, and variant styling', async () => {
        const element = createContainer();
        element.addToast({ title: 'Saved', message: 'Everything worked.', variant: 'success' });
        await Promise.resolve();

        const toast = element.shadowRoot.querySelector('.toast');
        expect(toast).not.toBeNull();
        expect(toast.classList.contains('toast-success')).toBe(true);
        expect(toast.querySelector('.toast-title').textContent).toBe('Saved');
        expect(toast.querySelector('.toast-message').textContent).toBe('Everything worked.');
    });

    it('omits the message paragraph when no message is given', async () => {
        const element = createContainer();
        element.addToast({ title: 'Done', variant: 'success' });
        await Promise.resolve();

        expect(element.shadowRoot.querySelector('.toast-message')).toBeNull();
    });

    it('defaults to the info variant for an unrecognized or missing variant', async () => {
        const element = createContainer();
        element.addToast({ title: 'Hmm', variant: 'not-a-real-variant' });
        await Promise.resolve();

        expect(element.shadowRoot.querySelector('.toast').classList.contains('toast-info')).toBe(true);
    });

    it('stacks multiple toasts', async () => {
        const element = createContainer();
        element.addToast({ title: 'First', variant: 'success' });
        element.addToast({ title: 'Second', variant: 'error' });
        await Promise.resolve();

        expect(element.shadowRoot.querySelectorAll('.toast').length).toBe(2);
    });

    it('auto-dismisses after at least 5 seconds but not immediately', async () => {
        jest.useFakeTimers();
        const element = createContainer();
        element.addToast({ title: 'Bye later', variant: 'success' });
        await Promise.resolve();
        expect(element.shadowRoot.querySelectorAll('.toast').length).toBe(1);

        jest.advanceTimersByTime(4999);
        await Promise.resolve();
        expect(element.shadowRoot.querySelectorAll('.toast').length).toBe(1);

        jest.advanceTimersByTime(1001);
        await Promise.resolve();
        expect(element.shadowRoot.querySelectorAll('.toast').length).toBe(0);
    });

    it('closes immediately and cancels the auto-dismiss timer when the close button is clicked', async () => {
        jest.useFakeTimers();
        const element = createContainer();
        element.addToast({ title: 'Close me', variant: 'success' });
        await Promise.resolve();

        element.shadowRoot.querySelector('.toast-close').click();
        await Promise.resolve();
        expect(element.shadowRoot.querySelectorAll('.toast').length).toBe(0);

        // Should not throw or resurrect the toast once its timer would have fired.
        jest.advanceTimersByTime(10000);
        await Promise.resolve();
        expect(element.shadowRoot.querySelectorAll('.toast').length).toBe(0);
    });

    it('closing one toast leaves the others untouched', async () => {
        const element = createContainer();
        element.addToast({ title: 'Keep', variant: 'success' });
        element.addToast({ title: 'Remove', variant: 'error' });
        await Promise.resolve();

        const closeButtons = element.shadowRoot.querySelectorAll('.toast-close');
        closeButtons[1].click();
        await Promise.resolve();

        const remaining = element.shadowRoot.querySelectorAll('.toast-title');
        expect(remaining.length).toBe(1);
        expect(remaining[0].textContent).toBe('Keep');
    });
});
